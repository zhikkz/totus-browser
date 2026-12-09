# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import network_hosts as subject  # noqa: E402


def dns_query(name):
    question = b"".join(bytes([len(label)]) + label.encode() for label in name.split(".")) + b"\x00"
    return struct.pack("!HHHHHH", 0x1234, 0x0100, 1, 0, 0, 0) + question + struct.pack("!HH", 1, 1)


def encode_name(name):
    return b"".join(bytes([len(label)]) + label.encode() for label in name.split(".")) + b"\x00"


def dns_response(name, alias, addresses):
    """A response with a CNAME from `name` to `alias` and A/AAAA records for `alias`, using compressed names."""
    question = encode_name(name) + struct.pack("!HH", 1, 1)
    cname_data = encode_name(alias)
    answers = struct.pack("!HHHIH", 0xC00C, 5, 1, 60, len(cname_data)) + cname_data
    alias_offset = 12 + len(question) + 12
    for address in addresses:
        record_type = 1 if len(address) == 4 else 28
        answers += struct.pack("!HHHIH", 0xC000 | alias_offset, record_type, 1, 60, len(address)) + address
    header = struct.pack("!HHHHHH", 0x1234, 0x8180, 1, 1 + len(addresses), 0, 0)
    return header + question + answers


def client_hello(server_name):
    name = server_name.encode()
    server_name_list = struct.pack("!BH", 0, len(name)) + name
    sni = struct.pack("!HHH", 0, len(server_name_list) + 2, len(server_name_list)) + server_name_list
    padding = struct.pack("!HH", 21, 1600) + bytes(1600)
    extensions = padding + sni
    body = (b"\x03\x03" + bytes(32) + b"\x00" + struct.pack("!H", 2) + b"\x13\x01" + b"\x01\x00"
            + struct.pack("!H", len(extensions)) + extensions)
    handshake = b"\x01" + len(body).to_bytes(3, "big") + body
    return b"\x16\x03\x01" + struct.pack("!H", len(handshake)) + handshake


def ipv4(protocol, payload):
    header = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(payload), 0, 0, 64, protocol, 0,
                         bytes([10, 0, 0, 2]), bytes([93, 184, 216, 34]))
    return header + payload


def udp(destination_port, payload):
    return ipv4(17, struct.pack("!HHHH", 50000, destination_port, 8 + len(payload), 0) + payload)


def tcp(destination_port, payload, source_port=50001):
    header = struct.pack("!HHIIBBHHH", source_port, destination_port, 0, 0, 5 << 4, 0x18, 65535, 0, 0)
    return ipv4(6, header + payload)


def ethernet(packet):
    return bytes(6) + bytes(6) + struct.pack("!H", 0x0800) + packet


def pcap(frames):
    data = struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1)
    for frame in frames:
        data += struct.pack("<IIII", 0, 0, len(frame), len(frame)) + frame
    return data


class NetworkHostsTests(unittest.TestCase):
    def test_blocked_domains_and_subdomains(self):
        for host in ["mozilla.org", "incoming.telemetry.mozilla.org", "firefox.settings.services.mozilla.com",
                     "accounts.firefox.com", "o1.ingest.sentry.io", "app.adjust.com", "WWW.MOZILLA.ORG."]:
            self.assertTrue(subject.is_blocked(host), host)

    def test_blocked_words_in_labels(self):
        self.assertTrue(subject.is_blocked("mozilla-ohttp.fastly-edge.com"))
        self.assertTrue(subject.is_blocked("mlpa-prod-prod-mozilla.global.ssl.fastly.net"))
        self.assertTrue(subject.is_blocked("tiles-cdn.prod.ads.prod.webservices.mozgcp.net"))

    def test_other_hosts_are_allowed(self):
        for host in ["example.com", "www.google.com", "notmozilla-like.example", "duckduckgo.com", "baidu.com"]:
            self.assertEqual(subject.is_blocked(host), host == "notmozilla-like.example", host)

    def test_hosts_from_dns_queries(self):
        data = pcap([ethernet(udp(53, dns_query("example.com"))),
                     ethernet(udp(53, dns_query("incoming.telemetry.mozilla.org")))])

        hosts = subject.hosts_in_capture(data)

        self.assertEqual(set(hosts), {"example.com", "incoming.telemetry.mozilla.org"})

    def test_hosts_from_client_hello_split_across_segments(self):
        hello = client_hello("firefox.settings.services.mozilla.com")
        data = pcap([ethernet(tcp(443, hello[:1000])), ethernet(tcp(443, hello[1000:]))])

        hosts = subject.hosts_in_capture(data)

        self.assertEqual(set(hosts), {"firefox.settings.services.mozilla.com"})

    def test_main_fails_on_blocked_host_and_missing_expectation(self):
        with tempfile.NamedTemporaryFile(suffix=".pcap") as file:
            file.write(pcap([ethernet(udp(53, dns_query("example.com")))]))
            file.flush()
            self.assertEqual(subject.main([file.name, "--expect", "example.com"]), 0)
            self.assertEqual(subject.main([file.name, "--expect", "wikipedia.org"]), 1)

        with tempfile.NamedTemporaryFile(suffix=".pcap") as file:
            file.write(pcap([ethernet(udp(53, dns_query("location.services.mozilla.com")))]))
            file.flush()
            self.assertEqual(subject.main([file.name]), 1)

    def test_dns_answers_follow_compressed_names(self):
        ipv6 = bytes(15) + b"\x01"
        message = dns_response("www.example.com", "edge.example.net", [bytes([93, 184, 216, 34]), ipv6])

        answers = subject.dns_answers(message)

        self.assertEqual(answers, [("www.example.com", bytes([93, 184, 216, 34])), ("www.example.com", ipv6)])
        self.assertEqual(subject.read_name(message, 12 + len(encode_name("www.example.com")) + 4 + 12),
                         "edge.example.net")

    def test_dns_answers_ignore_queries_and_truncated_messages(self):
        message = dns_response("example.com", "edge.example.net", [bytes([93, 184, 216, 34])])

        self.assertEqual(subject.dns_answers(dns_query("example.com")), [])
        self.assertEqual(subject.dns_answers(message[:-3]), [])
        self.assertEqual(subject.dns_answers(b"\x00" * 5), [])

    def test_dns_responses_do_not_count_as_lookups(self):
        message = dns_response("location.services.mozilla.com", "edge.example.net", [bytes([93, 184, 216, 34])])

        self.assertEqual(set(subject.hosts_in_capture(pcap([ethernet(udp(53, message))]))), set())

    def test_rejects_pcapng(self):
        with self.assertRaises(ValueError):
            list(subject.read_pcap(b"\x0a\x0d\x0d\x0a" + bytes(40)))

    def test_records_carry_micro_or_nanosecond_times(self):
        frame = ethernet(udp(53, dns_query("example.com")))
        micro = struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1)
        nano = struct.pack("<IHHiIII", 0xA1B23C4D, 2, 4, 0, 0, 65535, 1)
        record = struct.pack("<IIII", 1000, 500, len(frame), len(frame)) + frame

        self.assertEqual([(time, link) for time, link, _ in subject.pcap_records(micro + record)], [(1000.0005, 1)])
        self.assertEqual([(time, link) for time, link, _ in subject.pcap_records(nano + record)], [(1000.0000005, 1)])
        self.assertEqual(list(subject.read_pcap(micro + record)), [(1, frame)])


if __name__ == "__main__":
    unittest.main()
