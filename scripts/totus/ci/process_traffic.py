#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

"""Attributes the captured connections to processes.

macOS adds the sending process to every packet it captures through a PKTAP interface; tcpdump prints it as
`(en0, proc NAME:PID, …)`. The simulator's apps and daemons are ordinary processes on the Mac, so this tells
the app and the web views it starts apart from the simulator's own daemons and the rest of the runner.

Usage: process_traffic.py PKTAP.txt CAPTURE.pcap [options]
  PKTAP.txt            output of `tcpdump -i pktap,IFACE -n -tt -kNP -l FILTER`
  CAPTURE.pcap         the main capture: its DNS answers and TLS ClientHellos name the servers
  --processes FILE     `ps -axww -o pid=,comm=` snapshots, to map process IDs to executables
  --phases FILE        `EPOCH-SECONDS NAME` lines marking when each scenario started
  --app-path TEXT      part of the path of the app and its extensions, e.g. /Client.app/
  --simulator TEXT     part of the path of every simulator process, e.g. /CoreSimulator/
  --allow DOMAIN       a domain the app may reach (the pages the scenario opens); other hosts the app or its
                       web views reach are warnings
  --strict-phase NAME  in the scenarios named NAME or NAME/…, a host outside --allow that the app or its web views
                       reach or look up is an error, not a warning; the report lists what they reached there
  --forbid DOMAIN      a domain no process may reach or look up, such as trackers a scenario expects blocked
  --silent-phase NAME  in the scenarios named NAME or NAME/…, which send nothing themselves or only through a proxy
                       on loopback, anything the app or its web views send, even to an allowed host or a DNS query,
                       is an error: any UDP above all (QUIC, STUN, WebTransport), which no proxy here carries
  --forbid-lookup DOMAIN  a domain no process may look up, such as the target only the proxy may resolve
  --markdown FILE      append the report, e.g. to $GITHUB_STEP_SUMMARY

Exits 1 when a process reached a blocked host (network_hosts.is_blocked) or a forbidden one, or the app reached
an unexpected host in a strict scenario, sent anything in a silent one, or a forbidden name was looked up; 0
otherwise. Without process information in PKTAP.txt it warns and exits 0: network_hosts.py still checks every
host name.
"""

import argparse
import ipaddress
import re
import sys
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import network_hosts  # noqa: E402

SERVICE_PORTS = {53: "dns", 80: "http", 443: "https", 8443: "https", 3478: "stun", 19302: "stun"}
LINE = re.compile(r"^(\d+(?:\.\d+)?)\s+\((?P<meta>[^()]*)\)\s+IP6?\s+(?P<src>\S+)\s+>\s+(?P<dst>\S+):(?:\s(?P<rest>.*))?$")
PROC = re.compile(r"(?:^|[,\s])proc ([^:,()]*):(\d+)")
INCOMING = re.compile(r"(?:^|,)\s*in\s*(?:,|$)")
EPROC = re.compile(r"(?:^|[,\s])eproc ([^:,()]*):(\d+)")
DNS_QUESTION = re.compile(r"\b[A-Za-z0-9]+\? (\S+)")
APP, WEBKIT, SIMULATOR, HOST, UNKNOWN = "app", "app web view", "simulator", "runner", "unknown"
APP_KINDS = (APP, WEBKIT)
NOT_IN_PKTAP = "(not in the PKTAP capture)"


@dataclass
class Flow:
    """A connection or DNS query; `process` is the effective process, `via` the one that sent it if different."""
    process: str
    pid: str
    via: str
    source: str
    source_port: int
    destination: str
    destination_port: int
    protocol: str
    first_seen: float
    question: str = ""


@dataclass
class ProcessReport:
    kind: str
    hosts: dict = field(default_factory=lambda: defaultdict(set))


def split_endpoint(endpoint):
    address, _, port = endpoint.rpartition(".")
    return address, int(port) if port.isdigit() else None


def captured(protocol, destination_port):
    """Whether a packet is one this checks: any UDP (QUIC, STUN, WebTransport and DNS among it), and TCP to a
    service port."""
    return protocol == "udp" or destination_port in SERVICE_PORTS


def pktap_lines(text):
    """Yields (line match, flow key) for every outgoing UDP packet and TCP one to a service port, with or without a
    process."""
    for line in text.splitlines():
        match = LINE.match(line.strip())
        if not match or INCOMING.search(match["meta"]):
            continue
        source, source_port = split_endpoint(match["src"])
        destination, destination_port = split_endpoint(match["dst"])
        protocol = "tcp" if "Flags [" in (match["rest"] or "") else "udp"
        if destination_port is None or not captured(protocol, destination_port):
            continue
        yield match, (normalize_address(source), source_port, normalize_address(destination), destination_port,
                      protocol)


def read_pktap(text):
    """Outgoing flows, one per (source, source port, destination, destination port, protocol)."""
    flows = {}
    for match, key in pktap_lines(text):
        sender, effective = PROC.search(match["meta"]), EPROC.search(match["meta"])
        process = effective or sender
        source, source_port, destination, destination_port, protocol = key
        if not process or key in flows:
            continue
        rest = match["rest"] or ""
        name = process.group(1).strip() or "?"
        via = sender.group(1).strip() if sender and effective and sender.group(2) != effective.group(2) else ""
        question = DNS_QUESTION.search(rest) if destination_port == 53 else None
        flows[key] = Flow(name, process.group(2), via, source, source_port, destination, destination_port,
                          protocol, float(match.group(1)),
                          network_hosts.normalize(question.group(1)) if question else "")
    return list(flows.values())


def read_processes(text):
    """Maps process IDs to executable paths. The last snapshot that lists a process ID wins, except that a bare
    name never replaces a path: ps prints `(Client)` for a process that is exiting."""
    paths = {}
    for line in text.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) == 2 and parts[0].isdigit():
            pid, path = parts
            if path.startswith("/") or not paths.get(pid, "").startswith("/"):
                paths[pid] = path
    return paths


def read_phases(text):
    phases = []
    for line in text.splitlines():
        parts = line.strip().split(None, 1)
        if len(parts) == 2:
            try:
                phases.append((float(parts[0]), parts[1]))
            except ValueError:
                continue
    return sorted(phases)


def phase_at(phases, time):
    name = "before the first scenario"
    for start, phase in phases:
        if time >= start:
            name = phase
    return name


def kind_of(flow, paths, app_path, simulator):
    path = paths.get(flow.pid)
    if path is None or not path.startswith("/"):
        if app_path and flow.process == Path(app_path.rstrip("/")).stem:
            return APP
        return WEBKIT if flow.process.startswith("com.apple.WebK") else UNKNOWN
    if app_path and app_path in path:
        return APP
    if simulator and simulator in path:
        return WEBKIT if "/WebKit.framework/" in path or flow.process.startswith("com.apple.WebK") else SIMULATOR
    return HOST


def capture_names(data):
    """`(names by address, server name by flow)` from DNS answers and TLS ClientHellos in a pcap."""
    names, streams = defaultdict(set), defaultdict(bytearray)
    for link_type, frame in network_hosts.read_pcap(data):
        network = network_hosts.network_layer(link_type, frame)
        transport = network and network_hosts.transport_layer(*network)
        if not transport:
            continue
        protocol, source, destination, source_port, destination_port, payload = transport
        if protocol == "udp" and source_port == 53 and payload:
            for name, address in network_hosts.dns_answers(payload):
                names[str(ipaddress.ip_address(address))].add(name)
        elif protocol == "tcp" and destination_port in network_hosts.TLS_PORTS and payload:
            key = (str(ipaddress.ip_address(source)), source_port, str(ipaddress.ip_address(destination)),
                   destination_port)
            if len(streams[key]) < network_hosts.MAX_CLIENT_BYTES:
                streams[key] += payload
    server_names = {}
    for key, stream in streams.items():
        name = network_hosts.tls_server_name(bytes(stream))
        if name:
            server_names[key] = network_hosts.normalize(name)
    return names, server_names


def unrecorded_flows(data, pktap_text):
    """`(outgoing flows in the main capture, those of them PKTAP has no packet of)`. The PKTAP capture can drop
    packets while the main one keeps them all; flows it never saw are listed under NOT_IN_PKTAP."""
    seen = {key for _, key in pktap_lines(pktap_text)}
    flows = {}
    for time, link_type, frame in network_hosts.pcap_records(data):
        network = network_hosts.network_layer(link_type, frame)
        transport = network and network_hosts.transport_layer(*network)
        if not transport:
            continue
        protocol, source, destination, source_port, destination_port, payload = transport
        if not captured(protocol, destination_port) or (protocol == "udp" and source_port == 53):
            continue
        key = (str(ipaddress.ip_address(source)), source_port, str(ipaddress.ip_address(destination)),
               destination_port, protocol)
        if key not in flows:
            questions = network_hosts.dns_query_names(payload) if destination_port == 53 else []
            flows[key] = Flow(NOT_IN_PKTAP, "", "", key[0], source_port, key[2], destination_port, protocol, time,
                              network_hosts.normalize(questions[0]) if questions else "")
    return len(flows), [flow for key, flow in flows.items() if key not in seen]


def host_of(flow, names, server_names):
    key = (normalize_address(flow.source), flow.source_port, normalize_address(flow.destination),
           flow.destination_port)
    if key in server_names:
        return server_names[key]
    known = sorted(names.get(normalize_address(flow.destination), ()))
    return " / ".join(known) if known else flow.destination


def normalize_address(address):
    try:
        return str(ipaddress.ip_address(address))
    except ValueError:
        return address


def allowed(host, domains):
    return any(network_hosts.normalize(part) == domain or network_hosts.normalize(part).endswith("." + domain)
               for part in host.split(" / ") for domain in domains)


def build_report(flows, paths, phases, names, server_names, app_path, simulator):
    report = {}
    for flow in flows:
        label = f"{flow.process} ({flow.pid})" if flow.pid else flow.process
        label += f" via {flow.via}" if flow.via else ""
        entry = report.setdefault(label, ProcessReport(kind_of(flow, paths, app_path, simulator)))
        service = "dns" if flow.destination_port == 53 else f"{flow.protocol}/{flow.destination_port}"
        if service == "dns":
            host = flow.question or f"resolver {flow.destination}"
        else:
            host = host_of(flow, names, server_names)
        entry.hosts[(host, service)].add(phase_at(phases, flow.first_seen))
    return report


def in_phase(phase, names):
    return any(phase == name or phase.startswith(name + "/") for name in names)


def phase_traffic(report, name):
    """`(process, host, service)` for every connection or lookup by the app or its web views in scenario `name`."""
    return sorted((label, host, service) for label, entry in report.items() if entry.kind in APP_KINDS
                  for (host, service), phases in entry.hosts.items()
                  if any(in_phase(phase, [name]) for phase in phases))


def markdown_report(report, blocked, unexpected, coverage="", failures=frozenset()):
    text = "### Traffic by process\n\n" + (coverage + "\n\n" if coverage else "")
    text += "| Process | Kind | Host | Service | Scenarios |\n| --- | --- | --- | --- | --- |\n"
    order = {APP: 0, WEBKIT: 1, UNKNOWN: 2, SIMULATOR: 3, HOST: 4}
    for label, entry in sorted(report.items(), key=lambda item: (order[item[1].kind], item[0])):
        for (host, service), phases in sorted(entry.hosts.items()):
            failed = host in blocked or (label, host) in failures
            mark = " :x:" if failed else (" :warning:" if (label, host) in unexpected else "")
            text += f"| {label} | {entry.kind} | `{host}`{mark} | {service} | {', '.join(sorted(phases))} |\n"
    return text


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("pktap", type=Path)
    parser.add_argument("capture", type=Path)
    parser.add_argument("--processes", type=Path)
    parser.add_argument("--phases", type=Path)
    parser.add_argument("--app-path", default="")
    parser.add_argument("--simulator", default="")
    parser.add_argument("--allow", action="append", default=[])
    parser.add_argument("--strict-phase", action="append", default=[])
    parser.add_argument("--forbid", action="append", default=[])
    # Scenarios that send nothing, or only through a proxy on loopback, which the capture does not see: the app and
    # its web views must send nothing, not even a DNS query.
    parser.add_argument("--silent-phase", action="append", default=[])
    # Names only the proxy may resolve: a lookup of one by any process is an error.
    parser.add_argument("--forbid-lookup", action="append", default=[])
    parser.add_argument("--markdown", type=Path)
    args = parser.parse_args(argv)

    def read(path):
        return path.read_text(encoding="utf-8", errors="replace") if path and path.exists() else ""

    pktap_text = read(args.pktap)
    flows = read_pktap(pktap_text)
    if not flows:
        print("::warning title=Traffic by process::The capture has no process information (PKTAP); "
              "only network_hosts.py checked this run")
        return 0
    try:
        data = args.capture.read_bytes()
        names, server_names = capture_names(data)
        total, unrecorded = unrecorded_flows(data, pktap_text)
    except (OSError, ValueError) as error:
        print(f"::warning title=Traffic by process::Cannot read {args.capture}: {error}; hosts are addresses")
        names, server_names, total, unrecorded = {}, {}, 0, []
    coverage = ""
    if total:
        coverage = (f"PKTAP recorded {total - len(unrecorded)} of the {total} connections and DNS queries in the "
                    "main capture.")
        print(coverage)
        if unrecorded:
            print(f"::warning title=Traffic by process::PKTAP has no packet of {len(unrecorded)} of the {total} "
                  f"connections and DNS queries in the main capture; they are listed as {NOT_IN_PKTAP}")
    report = build_report(flows + unrecorded, read_processes(read(args.processes)), read_phases(read(args.phases)),
                          names, server_names, args.app_path, args.simulator)
    domains = [network_hosts.normalize(domain) for domain in args.allow]
    forbidden = [network_hosts.normalize(domain) for domain in args.forbid]
    forbidden_lookups = [network_hosts.normalize(domain) for domain in args.forbid_lookup]

    blocked, unexpected, failures, errors = set(), set(), set(), []
    for label, entry in sorted(report.items()):
        print(f"{label} [{entry.kind}]")
        for (host, service), phases in sorted(entry.hosts.items()):
            flags = []
            strict = sorted(phase for phase in phases if in_phase(phase, args.strict_phase))
            silent = sorted(phase for phase in phases if in_phase(phase, args.silent_phase))
            if any(network_hosts.is_blocked(part) for part in host.split(" / ")):
                blocked.add(host)
                flags.append("BLOCKED")
            elif allowed(host, forbidden):
                failures.add((label, host))
                flags.append("FORBIDDEN")
                errors.append(f"::error title=Forbidden host::{label} reached {host} {service}, which the "
                              "scenario expects to be blocked")
            elif service == "dns" and allowed(host, forbidden_lookups):
                failures.add((label, host))
                flags.append("FORBIDDEN-LOOKUP")
                errors.append(f"::error title=Local lookup::{label} looked up {host}, which only the proxy may "
                              "resolve")
            elif entry.kind in APP_KINDS and silent:
                failures.add((label, host))
                flags.append("SILENT")
                errors.append(f"::error title=Silent scenario::{label} reached {host} {service} in "
                              f"{', '.join(silent)}, where the app must send nothing the capture sees")
            elif entry.kind in APP_KINDS and strict and not allowed(host, domains):
                failures.add((label, host))
                flags.append("STRICT")
                errors.append(f"::error title=Unexpected host::{label} reached {host} {service} in "
                              f"{', '.join(strict)}, where only the scenario's pages may be reached")
            elif entry.kind in APP_KINDS and service != "dns" and not allowed(host, domains):
                unexpected.add((label, host))
                flags.append("UNEXPECTED")
            print(f"  {' '.join(flags) + ' ' if flags else ''}{host} {service} ({', '.join(sorted(phases))})")

    for name in args.strict_phase + args.silent_phase:
        traffic = phase_traffic(report, name)
        print(f"In {name}, the app and its web views reached "
              + ("nothing" if not traffic else "; ".join(f"{host} {service} ({label})"
                                                         for label, host, service in traffic)))
    for label, host in sorted(unexpected):
        print(f"::warning title=Unexpected host::{label} reached {host}, which is not one of the pages the "
              "scenario opens")
    for error in errors:
        print(error)
    for host in sorted(blocked):
        print(f"::error title=Blocked host::{host}")
    if args.markdown:
        with args.markdown.open("a", encoding="utf-8") as handle:
            handle.write(markdown_report(report, blocked, unexpected, coverage, failures))
    return 1 if blocked or failures else 0


if __name__ == "__main__":
    sys.exit(main())
