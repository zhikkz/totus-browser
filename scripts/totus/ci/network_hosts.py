#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Lists the host names in a packet capture and fails if any belongs to Mozilla or a telemetry service.

Host names come from DNS queries and from the server name (SNI) in TLS ClientHello messages, so the
check works without decrypting traffic. Every connection needs a DNS lookup first, so DNS covers
traffic that SNI misses (QUIC, plain HTTP).

Usage: network_hosts.py CAPTURE.pcap [--expect HOST ...]
  --expect HOST   also fail unless HOST was looked up, to prove the scenario actually ran
"""

import argparse
import struct
import sys
from collections import Counter, defaultdict

# A host is blocked if it is one of these domains or a subdomain of one.
BLOCKED_DOMAINS = [
    "mozilla.org",
    "mozilla.com",
    "mozilla.net",
    "mozilla.io",
    "mozilla.cloud",
    "mozaws.net",
    "mozgcp.net",
    "mozit.cloud",
    "allizom.org",
    "firefox.com",
    "firefox.com.cn",
    "firefoxusercontent.com",
    "getpocket.com",
    "pocket.co",
    "mozilla.social",
    "sentry.io",
    "sentry-cdn.com",
    "adjust.com",
    "adjust.io",
    "adjust.net.in",
    "braze.com",
    "leanplum.com",
    "branch.io",
    "app-measurement.com",
    "firebaseio.com",
    "crashlytics.com",
]
# A host is also blocked if any of its labels contains one of these words,
# e.g. mozilla-ohttp.fastly-edge.com or mlpa-prod-prod-mozilla.global.ssl.fastly.net.
BLOCKED_WORDS = ["mozilla", "firefox", "mozgcp", "mozaws", "allizom"]

DLT_NULL, DLT_EN10MB, DLT_RAW, DLT_LOOP, DLT_RAW_ALT, DLT_LINUX_SLL = 0, 1, 12, 108, 101, 113
TLS_PORTS = {443, 8443}
MAX_CLIENT_BYTES = 16384


def normalize(host):
    return host.strip().rstrip(".").lower()


def is_blocked(host):
    host = normalize(host)
    if any(host == domain or host.endswith("." + domain) for domain in BLOCKED_DOMAINS):
        return True
    return any(word in label for label in host.split(".") for word in BLOCKED_WORDS)


def read_pcap(data):
    """Yields (link type, packet bytes) for a classic pcap file."""
    for _, link_type, frame in pcap_records(data):
        yield link_type, frame


def pcap_records(data):
    """Yields (seconds since the epoch, link type, packet bytes) for a classic pcap file."""
    if len(data) < 24:
        raise ValueError("not a pcap file")
    magic = data[:4]
    if magic in (b"\xd4\xc3\xb2\xa1", b"\x4d\x3c\xb2\xa1"):
        endian = "<"
    elif magic in (b"\xa1\xb2\xc3\xd4", b"\xa1\xb2\x3c\x4d"):
        endian = ">"
    else:
        raise ValueError("unsupported capture format (expected pcap, not pcapng)")
    fraction = 1e9 if magic in (b"\x4d\x3c\xb2\xa1", b"\xa1\xb2\x3c\x4d") else 1e6
    link_type = struct.unpack(endian + "I", data[20:24])[0] & 0x0FFFFFFF
    offset = 24
    while offset + 16 <= len(data):
        seconds, part, captured = struct.unpack(endian + "III", data[offset:offset + 12])
        offset += 16
        yield seconds + part / fraction, link_type, data[offset:offset + captured]
        offset += captured


def network_layer(link_type, frame):
    """Returns (IP version, IP packet) or None."""
    if link_type == DLT_EN10MB:
        if len(frame) < 14:
            return None
        ether_type, offset = struct.unpack("!H", frame[12:14])[0], 14
        while ether_type in (0x8100, 0x88A8) and len(frame) >= offset + 4:
            ether_type, offset = struct.unpack("!H", frame[offset + 2:offset + 4])[0], offset + 4
        payload = frame[offset:]
        return {0x0800: (4, payload), 0x86DD: (6, payload)}.get(ether_type)
    if link_type in (DLT_NULL, DLT_LOOP):
        payload = frame[4:]
    elif link_type in (DLT_RAW, DLT_RAW_ALT):
        payload = frame
    elif link_type == DLT_LINUX_SLL:
        payload = frame[16:]
    else:
        return None
    if not payload:
        return None
    version = payload[0] >> 4
    return (version, payload) if version in (4, 6) else None


def transport_layer(version, packet):
    """Returns (protocol, source, destination, source port, destination port, payload) or None."""
    if version == 4:
        if len(packet) < 20:
            return None
        header_length = (packet[0] & 0x0F) * 4
        protocol = packet[9]
        source, destination = packet[12:16], packet[16:20]
        segment = packet[header_length:]
    else:
        if len(packet) < 40:
            return None
        protocol = packet[6]
        source, destination = packet[8:24], packet[24:40]
        segment = packet[40:]
    if protocol == 17 and len(segment) >= 8:
        source_port, destination_port = struct.unpack("!HH", segment[:4])
        return "udp", source, destination, source_port, destination_port, segment[8:]
    if protocol == 6 and len(segment) >= 20:
        source_port, destination_port = struct.unpack("!HH", segment[:4])
        data_offset = (segment[12] >> 4) * 4
        return "tcp", source, destination, source_port, destination_port, segment[data_offset:]
    return None


def dns_query_names(message):
    """Returns the question names of a DNS query message."""
    if len(message) < 12:
        return []
    flags, question_count = struct.unpack("!HH", message[2:6])
    if flags & 0x8000:
        return []
    names, offset = [], 12
    for _ in range(question_count):
        labels = []
        while offset < len(message):
            length = message[offset]
            offset += 1
            if length == 0:
                break
            if length & 0xC0:
                return names
            labels.append(message[offset:offset + length].decode("ascii", "replace"))
            offset += length
        offset += 4
        if labels:
            names.append(".".join(labels))
    return names


def skip_name(message, offset):
    """Returns the offset after a possibly compressed DNS name."""
    while offset < len(message):
        length = message[offset]
        if length & 0xC0 == 0xC0:
            return offset + 2
        offset += 1 + length
        if length == 0:
            return offset
    return offset


def read_name(message, offset, depth=0):
    labels = []
    while offset < len(message) and depth < 10:
        length = message[offset]
        if length & 0xC0 == 0xC0:
            pointer = struct.unpack("!H", message[offset:offset + 2])[0] & 0x3FFF
            return ".".join(labels + [read_name(message, pointer, depth + 1)]).strip(".")
        if length == 0:
            break
        labels.append(message[offset + 1:offset + 1 + length].decode("ascii", "replace"))
        offset += 1 + length
    return ".".join(labels)


def dns_answers(message):
    """Returns (name asked for, address bytes) for each A and AAAA record in a DNS response."""
    if len(message) < 12:
        return []
    flags, question_count, answer_count = struct.unpack("!HHH", message[2:8])
    if not flags & 0x8000:
        return []
    offset, asked = 12, None
    for _ in range(question_count):
        asked = asked or read_name(message, offset)
        offset = skip_name(message, offset) + 4
    found = []
    for _ in range(answer_count):
        offset = skip_name(message, offset)
        if offset + 10 > len(message):
            break
        record_type, _, _, length = struct.unpack("!HHIH", message[offset:offset + 10])
        offset += 10
        if offset + length > len(message):
            break
        if record_type in (1, 28) and length in (4, 16) and asked:
            found.append((normalize(asked), bytes(message[offset:offset + length])))
        offset += length
    return found


def tls_server_name(stream):
    """Returns the SNI of a TLS ClientHello at the start of a client byte stream, or None."""
    handshake = bytearray()
    offset = 0
    while offset + 5 <= len(stream) and stream[offset] == 0x16:
        length = struct.unpack("!H", stream[offset + 3:offset + 5])[0]
        handshake += stream[offset + 5:offset + 5 + length]
        offset += 5 + length
    if len(handshake) < 4 or handshake[0] != 0x01:
        return None
    body = handshake[4:4 + int.from_bytes(handshake[1:4], "big")]
    try:
        offset = 2 + 32
        offset += 1 + body[offset]
        offset += 2 + struct.unpack("!H", body[offset:offset + 2])[0]
        offset += 1 + body[offset]
        end = offset + 2 + struct.unpack("!H", body[offset:offset + 2])[0]
        offset += 2
        while offset + 4 <= min(end, len(body)):
            extension_type, extension_length = struct.unpack("!HH", body[offset:offset + 4])
            offset += 4
            if extension_type == 0:
                name_length = struct.unpack("!H", body[offset + 3:offset + 5])[0]
                return body[offset + 5:offset + 5 + name_length].decode("ascii", "replace")
            offset += extension_length
    except (IndexError, struct.error):
        return None
    return None


def hosts_in_capture(data):
    """Returns a Counter of host names seen in DNS queries and TLS ClientHellos."""
    hosts = Counter()
    streams = defaultdict(bytearray)
    for link_type, frame in read_pcap(data):
        network = network_layer(link_type, frame)
        if not network:
            continue
        transport = transport_layer(*network)
        if not transport:
            continue
        protocol, source, destination, source_port, destination_port, payload = transport
        if protocol == "udp" and destination_port in (53, 5353) and payload:
            hosts.update(normalize(name) for name in dns_query_names(payload))
        elif protocol == "tcp" and destination_port in TLS_PORTS and payload:
            stream = streams[(source, destination, source_port, destination_port)]
            if len(stream) < MAX_CLIENT_BYTES:
                stream += payload
    for stream in streams.values():
        name = tls_server_name(bytes(stream))
        if name:
            hosts[normalize(name)] += 1
    return hosts


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("capture")
    parser.add_argument("--expect", action="append", default=[])
    args = parser.parse_args(argv)

    with open(args.capture, "rb") as file:
        hosts = hosts_in_capture(file.read())

    print(f"{len(hosts)} host names seen:")
    for host, count in sorted(hosts.items()):
        print(f"  {'BLOCKED ' if is_blocked(host) else ''}{host} ({count})")

    failures = [host for host in hosts if is_blocked(host)]
    missing = [host for host in args.expect if normalize(host) not in hosts]
    if failures:
        print(f"\nFAIL: requests to blocked hosts: {', '.join(sorted(failures))}")
    if missing:
        print(f"\nFAIL: expected lookups not seen (the scenario did not run): {', '.join(missing)}")
    if not failures and not missing:
        print("\nOK: no blocked hosts")
    return 1 if failures or missing else 0


if __name__ == "__main__":
    sys.exit(main())
