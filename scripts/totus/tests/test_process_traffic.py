# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import contextlib
import io
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))
sys.path.insert(0, str(Path(__file__).resolve().parent))

import process_traffic as subject  # noqa: E402
from test_network_hosts import client_hello, dns_query, dns_response, pcap  # noqa: E402

APP_PATH = ("/Users/runner/Library/Developer/CoreSimulator/Devices/D1/data/Containers/Bundle/Application/A1/"
            "Client.app/Client")
WEBKIT_PATH = ("/Library/Developer/CoreSimulator/Volumes/iOS_23A/Library/Developer/CoreSimulator/Profiles/Runtimes/"
               "iOS 26.0.simruntime/Contents/Resources/RuntimeRoot/System/Library/Frameworks/WebKit.framework/"
               "XPCServices/com.apple.WebKit.Networking.xpc/com.apple.WebKit.Networking")
SIMULATOR_DAEMON = ("/Library/Developer/CoreSimulator/Volumes/iOS_23A/Library/Developer/CoreSimulator/Profiles/"
                    "Runtimes/iOS 26.0.simruntime/Contents/Resources/RuntimeRoot/usr/libexec/nsurlsessiond")
PROCESSES = f"""
  100 {APP_PATH}
  200 {WEBKIT_PATH}
  300 {SIMULATOR_DAEMON}
  400 /usr/sbin/mDNSResponder
  500 /usr/libexec/trustd
"""
PHASES = """
1000 first launch
1200 second launch
bad line
1100 idle
"""
PKTAP = """\
tcpdump: data link type PKTAP
1000.5 (en0, proc mDNSResponder:400, eproc Client:100, svc BE, out, so) IP 10.0.0.2.53001 > 10.0.0.1.53: 4660+ A? example.com. (29)
1000.6 (en0, proc mDNSResponder:400, svc BE, out, so) IP 10.0.0.2.53002 > 10.0.0.1.53: 4661+ Type65? www.wikipedia.org. (35)
1001.0 (en0, proc com.apple.WebKi:200, svc BE, out, so) IP 10.0.0.2.50001 > 93.184.216.34.443: Flags [S], seq 1, length 0
1001.1 (en0, proc com.apple.WebKi:200, svc BE, out, so) IP 10.0.0.2.50001 > 93.184.216.34.443: Flags [P.], seq 1:300, length 299
1101.0 (en0, proc Client:100, svc BE, out, so) IP 10.0.0.2.50002 > 151.101.1.1.443: Flags [S], seq 1, length 0
1201.0 (en0, proc nsurlsessiond:300, svc BE, out, so) IP6 2001:db8::2.50003 > 2001:db8::99.443: Flags [S], seq 1, length 0
1202.0 (en0, proc trustd:500, svc BE, out, so) IP 10.0.0.2.50004 > 17.0.0.1.80: Flags [S], seq 1, length 0
1203.0 (en0, proc Client:100, svc BE, in, so) IP 93.184.216.34.443 > 10.0.0.2.50001: Flags [S.], seq 1, length 0
1204.0 (en0, proc Client:100, svc BE, out, so) IP 10.0.0.2.50005 > 10.0.0.9.22: Flags [S], seq 1, length 0
1205.0 IP 10.0.0.2.50006 > 10.0.0.9.443: Flags [S], seq 1, length 0
"""


def ip_frame(version, protocol, source, destination, segment):
    if version == 4:
        header = struct.pack("!BBHHHBBH4s4s", 0x45, 0, 20 + len(segment), 0, 0, 64, protocol, 0, source, destination)
        ether_type = 0x0800
    else:
        header = struct.pack("!IHBB16s16s", 6 << 28, len(segment), protocol, 64, source, destination)
        ether_type = 0x86DD
    return bytes(12) + struct.pack("!H", ether_type) + header + segment


def udp_frame(source, destination, source_port, destination_port, payload):
    segment = struct.pack("!HHHH", source_port, destination_port, 8 + len(payload), 0) + payload
    return ip_frame(4, 17, source, destination, segment)


def tcp_frame(source, destination, source_port, destination_port, payload, version=4):
    header = struct.pack("!HHIIBBHHH", source_port, destination_port, 0, 0, 5 << 4, 0x18, 65535, 0, 0)
    return ip_frame(version, 6, source, destination, header + payload)


LOCAL, RESOLVER = bytes([10, 0, 0, 2]), bytes([10, 0, 0, 1])
EXAMPLE, FASTLY = bytes([93, 184, 216, 34]), bytes([151, 101, 1, 1])
LOCAL6, SERVER6 = bytes.fromhex("20010db8" + "00" * 11 + "02"), bytes.fromhex("20010db8" + "00" * 11 + "99")


def capture(fastly_name="www.wikipedia.org"):
    return pcap([
        udp_frame(RESOLVER, LOCAL, 53, 53001, dns_response("example.com", "edge.example.net", [EXAMPLE])),
        udp_frame(RESOLVER, LOCAL, 53, 53002, dns_response(fastly_name, "dyna.wikimedia.org", [FASTLY])),
        tcp_frame(LOCAL, EXAMPLE, 50001, 443, client_hello("example.com")),
        tcp_frame(LOCAL6, SERVER6, 50003, 443, client_hello("mesu.apple.com"), version=6),
    ])


def timed_pcap(records):
    data = struct.pack("<IHHiIII", 0xA1B2C3D4, 2, 4, 0, 0, 65535, 1)
    for seconds, frame in records:
        data += struct.pack("<IIII", seconds, 0, len(frame), len(frame)) + frame
    return data


def capture_with_unrecorded_flows():
    return timed_pcap([
        (1000, udp_frame(RESOLVER, LOCAL, 53, 53001, dns_response("example.com", "edge.example.net", [EXAMPLE]))),
        (1001, tcp_frame(LOCAL, EXAMPLE, 50001, 443, client_hello("example.com"))),
        (1001, tcp_frame(LOCAL, EXAMPLE, 50001, 443, b"")),
        (1150, udp_frame(LOCAL, RESOLVER, 53009, 53, dns_query("WWW.Wikipedia.org"))),
        (1250, tcp_frame(LOCAL, FASTLY, 50009, 443, client_hello("www.wikipedia.org"))),
    ])


class ParsingTests(unittest.TestCase):
    def test_reads_outgoing_service_flows_once(self):
        flows = subject.read_pktap(PKTAP)

        self.assertEqual([(flow.process, flow.pid, flow.destination, flow.destination_port, flow.protocol)
                          for flow in flows],
                         [("Client", "100", "10.0.0.1", 53, "udp"),
                          ("mDNSResponder", "400", "10.0.0.1", 53, "udp"),
                          ("com.apple.WebKi", "200", "93.184.216.34", 443, "tcp"),
                          ("Client", "100", "151.101.1.1", 443, "tcp"),
                          ("nsurlsessiond", "300", "2001:db8::99", 443, "tcp"),
                          ("trustd", "500", "17.0.0.1", 80, "tcp")])
        self.assertEqual(flows[0].via, "mDNSResponder")
        self.assertEqual(flows[1].via, "")
        self.assertEqual([flow.question for flow in flows[:2]], ["example.com", "www.wikipedia.org"])
        self.assertEqual(flows[4].source, "2001:db8::2")
        self.assertEqual(flows[2].first_seen, 1001.0)

    def test_reads_processes_and_phases(self):
        self.assertEqual(subject.read_processes(PROCESSES + "  100 /bin/other\nnot a pid\n")["100"], "/bin/other")
        self.assertEqual(subject.read_processes(PROCESSES)["200"], WEBKIT_PATH)
        self.assertEqual(subject.read_processes(PROCESSES + "  100 (Client)\n")["100"], APP_PATH)
        self.assertEqual(subject.read_processes("  600 (Client)\n  600 /bin/other\n")["600"], "/bin/other")

        phases = subject.read_phases(PHASES)

        self.assertEqual(phases, [(1000.0, "first launch"), (1100.0, "idle"), (1200.0, "second launch")])
        self.assertEqual(subject.phase_at(phases, 999), "before the first scenario")
        self.assertEqual(subject.phase_at(phases, 1100), "idle")
        self.assertEqual(subject.phase_at(phases, 5000), "second launch")

    def test_kinds(self):
        paths = subject.read_processes(PROCESSES)
        flows = {flow.pid: flow for flow in subject.read_pktap(PKTAP)}

        def kind(pid, known=paths):
            return subject.kind_of(flows[pid], known, "/Client.app/Client", "/CoreSimulator/")

        self.assertEqual(kind("100"), subject.APP)
        self.assertEqual(kind("200"), subject.WEBKIT)
        self.assertEqual(kind("300"), subject.SIMULATOR)
        self.assertEqual(kind("500"), subject.HOST)
        self.assertEqual(kind("100", {}), subject.APP)
        self.assertEqual(kind("200", {}), subject.WEBKIT)
        self.assertEqual(kind("500", {}), subject.UNKNOWN)
        self.assertEqual(kind("100", {"100": "(Client)"}), subject.APP)
        self.assertEqual(kind("200", {"200": "(com.apple.WebKit.Networking)"}), subject.WEBKIT)

    def test_names_from_dns_answers_and_client_hellos(self):
        names, server_names = subject.capture_names(capture())

        self.assertEqual(names["93.184.216.34"], {"example.com"})
        self.assertEqual(names["151.101.1.1"], {"www.wikipedia.org"})
        self.assertEqual(server_names[("10.0.0.2", 50001, "93.184.216.34", 443)], "example.com")
        self.assertEqual(server_names[("2001:db8::2", 50003, "2001:db8::99", 443)], "mesu.apple.com")

    def test_report_names_hosts_and_scenarios(self):
        names, server_names = subject.capture_names(capture())
        report = subject.build_report(subject.read_pktap(PKTAP), subject.read_processes(PROCESSES),
                                      subject.read_phases(PHASES), names, server_names, "/Client.app/Client",
                                      "/CoreSimulator/")

        self.assertEqual(report["Client (100) via mDNSResponder"].hosts, {("example.com", "dns"): {"first launch"}})
        self.assertEqual(report["com.apple.WebKi (200)"].hosts, {("example.com", "tcp/443"): {"first launch"}})
        self.assertEqual(report["Client (100)"].hosts, {("www.wikipedia.org", "tcp/443"): {"idle"}})
        self.assertEqual(report["nsurlsessiond (300)"].hosts, {("mesu.apple.com", "tcp/443"): {"second launch"}})
        self.assertEqual(report["trustd (500)"].hosts, {("17.0.0.1", "tcp/80"): {"second launch"}})
        self.assertEqual(report["trustd (500)"].kind, subject.HOST)


    def test_flows_pktap_never_saw_are_unrecorded(self):
        total, unrecorded = subject.unrecorded_flows(capture_with_unrecorded_flows(), PKTAP)

        self.assertEqual(total, 3)
        self.assertEqual([(flow.destination, flow.destination_port, flow.question, flow.first_seen)
                          for flow in unrecorded],
                         [("10.0.0.1", 53, "www.wikipedia.org", 1150.0), ("151.101.1.1", 443, "", 1250.0)])

    def test_report_lists_unrecorded_flows_without_a_process(self):
        data = capture_with_unrecorded_flows()
        names, server_names = subject.capture_names(data)
        _, unrecorded = subject.unrecorded_flows(data, PKTAP)
        report = subject.build_report(unrecorded, subject.read_processes(PROCESSES), subject.read_phases(PHASES),
                                      names, server_names, "/Client.app/Client", "/CoreSimulator/")

        entry = report[subject.NOT_IN_PKTAP]
        self.assertEqual(entry.kind, subject.UNKNOWN)
        self.assertEqual(entry.hosts, {("www.wikipedia.org", "dns"): {"idle"},
                                       ("www.wikipedia.org", "tcp/443"): {"second launch"}})

    def test_pktap_lines_without_a_process_still_count_as_seen(self):
        line = "1206.0 (en0, svc BE, out) IP 10.0.0.2.50007 > 10.0.0.9.443: Flags [S], seq 1, length 0\n"
        total, unrecorded = subject.unrecorded_flows(
            pcap([tcp_frame(LOCAL, bytes([10, 0, 0, 9]), 50007, 443, b"")]), PKTAP + line)

        self.assertEqual((total, unrecorded), (1, []))
        self.assertNotIn("10.0.0.9", [flow.destination for flow in subject.read_pktap(PKTAP + line)])


class MainTests(unittest.TestCase):
    def run_main(self, pktap, data, *extra, phases=PHASES):
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            (folder / "pktap.txt").write_text(pktap)
            (folder / "capture.pcap").write_bytes(data)
            (folder / "processes.txt").write_text(PROCESSES)
            (folder / "phases.txt").write_text(phases)
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                status = subject.main([str(folder / "pktap.txt"), str(folder / "capture.pcap"),
                                       "--processes", str(folder / "processes.txt"),
                                       "--phases", str(folder / "phases.txt"),
                                       "--app-path", "/Client.app/Client", "--simulator", "/CoreSimulator/",
                                       "--markdown", str(folder / "summary.md"), *extra])
            summary = (folder / "summary.md").read_text() if (folder / "summary.md").exists() else ""
        return status, output.getvalue(), summary

    def test_allowed_pages_pass(self):
        status, output, summary = self.run_main(PKTAP, capture(), "--allow", "example.com",
                                                "--allow", "wikipedia.org")

        self.assertEqual(status, 0)
        self.assertNotIn("::warning", output)
        self.assertIn("PKTAP recorded 2 of the 2 connections and DNS queries in the main capture.", output)
        self.assertIn("PKTAP recorded 2 of the 2", summary)
        self.assertIn("| Client (100) | app | `www.wikipedia.org` | tcp/443 | idle |", summary)
        self.assertLess(summary.index("Client (100)"), summary.index("nsurlsessiond (300)"))

    def test_unexpected_app_host_warns(self):
        status, output, summary = self.run_main(PKTAP, capture(), "--allow", "example.com")

        self.assertEqual(status, 0)
        self.assertIn("::warning title=Unexpected host::Client (100) reached www.wikipedia.org", output)
        self.assertNotIn("nsurlsessiond (300) reached", output)
        self.assertIn("`www.wikipedia.org` :warning:", summary)

    def test_blocked_host_fails_for_any_process(self):
        status, output, summary = self.run_main(PKTAP, capture("incoming.telemetry.mozilla.org"),
                                                "--allow", "example.com")

        self.assertEqual(status, 1)
        self.assertIn("::error title=Blocked host::incoming.telemetry.mozilla.org", output)
        self.assertIn("`incoming.telemetry.mozilla.org` :x:", summary)

    def test_unexpected_app_host_in_a_strict_phase_fails(self):
        status, output, summary = self.run_main(PKTAP, capture(), "--allow", "example.com",
                                                "--strict-phase", "idle")

        self.assertEqual(status, 1)
        self.assertIn("::error title=Unexpected host::Client (100) reached www.wikipedia.org tcp/443 in idle,", output)
        self.assertIn("In idle, the app and its web views reached www.wikipedia.org tcp/443 (Client (100))", output)
        self.assertIn("`www.wikipedia.org` :x:", summary)

    def test_strict_phase_covers_its_subphases_and_lists_allowed_traffic(self):
        phases = PHASES + "1100.5 idle/page\n"
        status, output, _ = self.run_main(PKTAP, capture(), "--allow", "example.com", "--allow", "wikipedia.org",
                                          "--strict-phase", "idle", "--strict-phase", "second launch",
                                          phases=phases)

        self.assertEqual(status, 0)
        self.assertIn("In idle, the app and its web views reached www.wikipedia.org tcp/443 (Client (100))", output)
        self.assertIn("In second launch, the app and its web views reached nothing", output)

    def test_app_lookups_count_in_a_strict_phase(self):
        status, output, _ = self.run_main(PKTAP, capture(), "--strict-phase", "first launch")

        self.assertEqual(status, 1)
        self.assertIn("reached example.com dns in first launch", output)

    def test_strict_phase_ignores_other_processes(self):
        status, output, _ = self.run_main(PKTAP, capture(), "--allow", "example.com", "--allow", "wikipedia.org",
                                          "--strict-phase", "second launch")

        self.assertEqual(status, 0)
        self.assertNotIn("::error", output)

    def test_forbidden_host_fails_for_any_process(self):
        status, output, summary = self.run_main(PKTAP, capture(), "--allow", "example.com", "--allow", "wikipedia.org",
                                                "--forbid", "apple.com")

        self.assertEqual(status, 1)
        self.assertIn("::error title=Forbidden host::nsurlsessiond (300) reached mesu.apple.com tcp/443", output)
        self.assertIn("`mesu.apple.com` :x:", summary)

    def test_app_traffic_in_a_silent_phase_fails_even_to_allowed_hosts(self):
        status, output, summary = self.run_main(PKTAP, capture(), "--allow", "example.com", "--allow", "wikipedia.org",
                                                "--silent-phase", "idle")

        self.assertEqual(status, 1)
        self.assertIn("::error title=Silent scenario::Client (100) reached www.wikipedia.org tcp/443 in idle,", output)
        self.assertIn("In idle, the app and its web views reached www.wikipedia.org tcp/443 (Client (100))", output)
        self.assertIn("`www.wikipedia.org` :x:", summary)

    def test_a_silent_phase_without_app_traffic_passes(self):
        status, output, _ = self.run_main(PKTAP, capture(), "--allow", "example.com", "--allow", "wikipedia.org",
                                          "--silent-phase", "second launch")

        self.assertEqual(status, 0)
        self.assertIn("In second launch, the app and its web views reached nothing", output)

    def test_app_lookups_count_in_a_silent_phase(self):
        status, output, _ = self.run_main(PKTAP, capture(), "--allow", "example.com", "--allow", "wikipedia.org",
                                          "--silent-phase", "first launch")

        self.assertEqual(status, 1)
        self.assertIn("reached example.com dns in first launch, where the app must send nothing the capture sees", output)

    def test_any_udp_of_the_web_views_in_a_silent_phase_fails(self):
        quic = ("1101.5 (en0, proc com.apple.WebKi:200, svc BE, out, so) IP 10.0.0.2.61001 > 104.18.1.1.443: "
                "UDP, length 1200\n"
                "1101.6 (en0, proc com.apple.WebKi:200, svc BE, out, so) IP 10.0.0.2.61002 > 74.125.1.1.19305: "
                "UDP, length 20\n"
                "1101.7 (en0, proc Client:100, svc BE, in, so) IP 104.18.1.1.443 > 10.0.0.2.61001: UDP, length 1200\n")
        status, output, summary = self.run_main(PKTAP + quic, capture(), "--allow", "example.com",
                                                "--allow", "wikipedia.org", "--silent-phase", "idle")

        self.assertEqual(status, 1)
        self.assertIn("::error title=Silent scenario::com.apple.WebKi (200) reached 104.18.1.1 udp/443 in idle,", output)
        self.assertIn("reached 74.125.1.1 udp/19305 in idle", output)
        self.assertNotIn("10.0.0.2 udp/61001", output, "A packet coming in is not one the app sent")
        self.assertIn("udp/443", summary)

    def test_forbidden_lookup_fails_for_any_process_but_not_connections(self):
        status, output, _ = self.run_main(PKTAP, capture(), "--allow", "example.com", "--allow", "wikipedia.org",
                                          "--forbid-lookup", "wikipedia.org")

        self.assertEqual(status, 1)
        self.assertIn("::error title=Local lookup::mDNSResponder (400) looked up www.wikipedia.org", output)
        self.assertNotIn("Client (100) looked up", output)
        self.assertNotIn("reached www.wikipedia.org tcp/443", output)

    def test_flows_missing_from_pktap_warn_and_are_listed(self):
        status, output, summary = self.run_main(PKTAP, capture_with_unrecorded_flows(), "--allow", "example.com",
                                                "--allow", "wikipedia.org")

        self.assertEqual(status, 0)
        self.assertIn("PKTAP recorded 1 of the 3 connections and DNS queries in the main capture.", output)
        self.assertIn("::warning title=Traffic by process::PKTAP has no packet of 2 of the 3 connections", output)
        self.assertIn(f"| {subject.NOT_IN_PKTAP} | unknown | `www.wikipedia.org` | tcp/443 | second launch |",
                      summary)

    def test_missing_process_information_warns(self):
        status, output, summary = self.run_main("1000.0 IP 10.0.0.2.5 > 10.0.0.1.53: 1+ A? x. (1)\n", b"")

        self.assertEqual(status, 0)
        self.assertIn("::warning title=Traffic by process::", output)
        self.assertEqual(summary, "")


if __name__ == "__main__":
    unittest.main()
