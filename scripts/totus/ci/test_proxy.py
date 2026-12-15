#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""A proxy on loopback for the CI capture: HTTP CONNECT on one port, SOCKS5 on another.

It never sends a DNS query. It connects to IP addresses and to the names given with --resolve, which CI looks
up before the capture starts; it refuses any other name. Names under .test are pages it serves itself. So a DNS
query for the target during the capture can only come from the app.

http://control.totus.test/stop closes both ports and every tunnel and ends the proxy, so the app's next requests
fail as if the proxy had gone away. http://webrtc.totus.test/ is a page that says whether it, the frames it adds
(blank, srcdoc, written as markup, one inside another) and a worker have WebRTC or WebTransport, tries
WebTransport, and lists the ICE candidates it gets. http://http3.totus.test/ requests a page of HTTP3_HOST, which
advertises HTTP/3, six times and lists the protocol of each response: through the proxy none may be h3, and CI's
capture shows whether the app sent any UDP itself. http://language.totus.test/ shows the request's Accept-Language
header and the languages the page and a worker read.
http://requests.totus.test/ is a page with an image, a file to download and a Wallet pass, for the requests the app
makes for a tab; each of its responses sets a cookie named after the file and how many times it was asked for
(totus-image-2 on the second request of the image), so tab_requests.py can tell which request set a cookie.

Every request is logged on one line:
    ACCEPT <http|socks> <client port>
    HTTP CONNECT <host>:<port>       SOCKS CONNECT <host>:<port> (name|address)
    PAGE <host><path> accept=<first type of its Accept header, or -> cookies=<names of the cookies it carried, or ->
    REFUSED <host>                   STOPPED                    LANGUAGE <Accept-Language of the language page>
    CLOSED <host>:<port> client <port>: <seconds> s, <bytes> up, <bytes> down, first bytes up after <seconds> s
"""

import argparse
import base64
import html
import ipaddress
import select
import socket
import socketserver
import sys
import threading
import time
import urllib.parse

CONTROL_HOST = "control.totus.test"
STOPPED_TEXT = "Totus test proxy stopped"
# A host that serves HTTP/3 and advertises it with Alt-Svc. CI looks it up before the capture starts.
HTTP3_HOST = "cloudflare-quic.com"
WEBRTC_PAGE = """<!DOCTYPE html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>WebRTC</title></head>
<body><p id="available"></p><p id="interfaces"></p><p id="transport"></p><p id="status">Gathering</p>
<ul id="list"></ul>
<script>
const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));
const list = document.getElementById("list");
const status = document.getElementById("status");
const frames = {};
const blank = document.createElement("iframe");
document.body.appendChild(blank);
frames["blank frame"] = blank;
const source = document.createElement("iframe");
source.srcdoc = "<p>frame</p>";
document.body.appendChild(source);
frames["source frame"] = source;
const holder = document.createElement("div");
holder.innerHTML = "<iframe></iframe>";
document.body.appendChild(holder);
frames["markup frame"] = holder.firstChild;
const nested = blank.contentDocument.createElement("iframe");
blank.contentDocument.body.appendChild(nested);
frames["nested frame"] = nested;
const sourceLoaded = new Promise((resolve) => source.addEventListener("load", resolve, {once: true}));
// Interfaces of WebRTC that can connect; the encoded-transform ones only process frames a connection gives them.
const rtcNames = (scope) => Object.getOwnPropertyNames(scope)
  .filter((name) => /^(webkit)?RTC/.test(name) && !/^RTC(Encoded|RtpScript|Transform)/.test(name));
const found = [];
function finish(reason) {
  const types = found.map((candidate) => candidate.type);
  status.textContent = "Finished: " + found.length + " candidates, " + types.filter((t) => t === "srflx").length +
    " server reflexive, " + types.filter((t) => t === "relay").length + " relay (" + reason + ")";
}
function gather() {
  return new Promise((resolve) => {
    try {
      const connection = new RTCPeerConnection({iceServers: [{urls: "stun:stun.l.google.com:19302"}]});
      connection.createDataChannel("totus");
      connection.onicecandidate = (event) => {
        if (!event.candidate) { resolve("complete"); return; }
        const candidate = event.candidate;
        found.push(candidate);
        const item = document.createElement("li");
        item.textContent = "Candidate: " + candidate.type + " " + (candidate.address || "?") + " " + candidate.protocol;
        list.appendChild(item);
      };
      connection.createOffer().then((offer) => connection.setLocalDescription(offer))
        .catch((error) => resolve("error " + error));
      setTimeout(() => resolve("timeout"), 20000);
    } catch (error) {
      resolve("unavailable " + error);
    }
  });
}
function workerHasWebTransport() {
  return Promise.race([
    new Promise((resolve) => {
      try {
        const code = new Blob(["postMessage(String('WebTransport' in self))"], {type: "text/javascript"});
        const worker = new Worker(URL.createObjectURL(code));
        worker.onmessage = (event) => resolve(event.data);
        worker.onerror = () => resolve("error");
      } catch (error) {
        resolve("error " + error);
      }
    }),
    sleep(5000).then(() => "no answer")
  ]);
}
async function tryWebTransport() {
  if (!("WebTransport" in window)) { return "unavailable"; }
  try {
    const transport = new WebTransport("https://__HTTP3_HOST__/");
    return await Promise.race([transport.ready.then(() => "connected", (error) => "failed " + error),
                               sleep(15000).then(() => "timeout")]);
  } catch (error) {
    return "failed " + error;
  }
}
async function main() {
  await Promise.race([sourceLoaded, sleep(5000)]);
  const windows = {page: window};
  for (const [name, frame] of Object.entries(frames)) { windows[name] = frame.contentWindow; }
  document.getElementById("available").textContent = "Available: " +
    Object.entries(windows).map(([name, scope]) => name + " " + ("RTCPeerConnection" in scope)).join(", ");
  const names = new Set();
  Object.values(windows).forEach((scope) => rtcNames(scope).forEach((name) => names.add(name)));
  document.getElementById("interfaces").textContent = "Interfaces: " + ([...names].sort().join(" ") || "none");
  const inFrames = Object.entries(windows).some(([name, scope]) => name !== "page" && "WebTransport" in scope);
  const worker = await workerHasWebTransport();
  const attempt = await tryWebTransport();
  document.getElementById("transport").textContent = "WebTransport: page " + ("WebTransport" in window) +
    ", frames " + inFrames + ", worker " + worker + ", attempt " + attempt;
  finish(await gather());
}
main();
</script></body></html>
""".replace("__HTTP3_HOST__", HTTP3_HOST)
HTTP3_PAGE = """<!DOCTYPE html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>HTTP/3</title></head>
<body><p id="protocols">Loading</p><p id="status"></p>
<script>
const sleep = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));
async function main() {
  // The first response advertises HTTP/3 with Alt-Svc; the later ones would use it if the app tried QUIC.
  let failures = 0;
  for (let index = 0; index < 6; index++) {
    try {
      await fetch("https://__HTTP3_HOST__/?totus=" + index, {mode: "no-cors", cache: "no-store"});
    } catch (error) {
      failures++;
    }
    await sleep(1500);
  }
  const protocols = performance.getEntriesByType("resource")
    .filter((entry) => entry.name.includes("__HTTP3_HOST__"))
    .map((entry) => entry.nextHopProtocol || "unknown");
  document.getElementById("protocols").textContent = "Protocols: " + (protocols.join(" ") || "none");
  document.getElementById("status").textContent = "Finished: " + (6 - failures) + " of 6 requests answered";
}
main();
</script></body></html>
""".replace("__HTTP3_HOST__", HTTP3_HOST)
PAGES = {"webrtc.totus.test": WEBRTC_PAGE, "http3.totus.test": HTTP3_PAGE}
LANGUAGE_HOST = "language.totus.test"
LANGUAGE_PAGE = """<!DOCTYPE html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Language</title></head>
<body><p id="header">Header: __ACCEPT_LANGUAGE__</p><p id="page">Loading</p><p id="worker"></p><p id="status"></p>
<script>
const describe = (scope) => scope.navigator.language + " [" + Array.from(scope.navigator.languages).join(" ") + "] "
  + new scope.Intl.DateTimeFormat().resolvedOptions().locale;
async function main() {
  document.getElementById("page").textContent = "Page: " + describe(window);
  const source = "const d = " + describe.toString() + "; postMessage(d(self));";
  const worker = await Promise.race([
    new Promise((resolve) => {
      new Worker(URL.createObjectURL(new Blob([source]))).onmessage = (event) => resolve(event.data);
    }),
    new Promise((resolve) => setTimeout(() => resolve("no answer"), 5000))
  ]);
  document.getElementById("worker").textContent = "Worker: " + worker;
  document.getElementById("status").textContent = "Finished: language";
}
main();
</script></body></html>
"""
REQUESTS_HOST = "requests.totus.test"
REQUESTS_PAGE = """<!DOCTYPE html>
<html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Tab requests</title></head>
<body><h1>Totus tab requests</h1>
<p><a href="/linked"><img src="/image.png" alt="Totus test image" width="200" height="200"></a></p>
<p><a href="/download.bin">Download the test file</a></p>
<p><a href="/pass.pkpass">Add the test pass</a></p>
</body></html>
"""
# A 1×1 PNG, shown large enough on the page to be long-pressed. The image is in a link because the app's menu for
# a long press, with Copy Image and Save Image, comes only for links: WebKit gives it no element without one.
PNG = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")
# path: (cookie name, content type, extra headers, body)
REQUESTS_FILES = {
    "/": ("page", "text/html; charset=utf-8", [], REQUESTS_PAGE.encode("utf-8")),
    "/image.png": ("image", "image/png", [], PNG),
    "/download.bin": ("download", "application/octet-stream",
                      ['Content-Disposition: attachment; filename="totus-test.bin"'], b"Totus test file\n" * 64),
    "/pass.pkpass": ("pass", "application/vnd.apple.pkpass", [], b"not a signed pass"),
}


def read_head(connection, buffered=b"", limit=65536):
    """`(head, rest)`: the bytes up to the blank line that ends an HTTP head, and what came after them."""
    data = buffered
    while b"\r\n\r\n" not in data:
        if len(data) > limit:
            raise ConnectionError("HTTP head too long")
        chunk = connection.recv(65536)
        if not chunk:
            raise ConnectionError("closed before the end of the HTTP head")
        data += chunk
    end = data.index(b"\r\n\r\n") + 4
    return data[:end], data[end:]


def recv_exact(connection, count):
    data = b""
    while len(data) < count:
        chunk = connection.recv(count - len(data))
        if not chunk:
            raise ConnectionError("closed in the middle of a message")
        data += chunk
    return data


def split_authority(authority):
    """`(host, port)` from `host:port` or `[v6]:port`."""
    host, _, port = authority.rpartition(":")
    return host.strip("[]"), int(port)


def relay(first, second):
    """Copies bytes both ways until either side closes. Returns the bytes sent from `first`, the bytes sent from
    `second`, and the time `first` first sent something (None if it never did)."""
    sockets = [first, second]
    counts = {id(first): 0, id(second): 0}
    first_data = None
    try:
        while True:
            readable, _, _ = select.select(sockets, [], [], 120)
            if not readable:
                break
            for source in readable:
                data = source.recv(65536)
                if not data:
                    return counts[id(first)], counts[id(second)], first_data
                if source is first and first_data is None:
                    first_data = time.time()
                counts[id(source)] += len(data)
                (second if source is first else first).sendall(data)
    except (OSError, ValueError):
        pass
    return counts[id(first)], counts[id(second)], first_data


def response(status, body, content_type="text/html; charset=utf-8", headers=()):
    data = body if isinstance(body, bytes) else body.encode("utf-8")
    extra = "".join(f"{header}\r\n" for header in headers)
    return (f"HTTP/1.1 {status}\r\nContent-Type: {content_type}\r\nContent-Length: {len(data)}\r\n"
            f"Cache-Control: no-store\r\n{extra}Connection: close\r\n\r\n").encode("ascii") + data


def header_values(head, header):
    """The values of a header in an HTTP head."""
    values = []
    for line in head.decode("latin-1").split("\r\n")[1:]:
        name, _, value = line.partition(":")
        if name.strip().lower() == header:
            values.append(value.strip())
    return values


def cookie_names(head):
    """The names of the cookies in the Cookie headers of an HTTP head, sorted."""
    return sorted({part.split("=", 1)[0].strip()
                   for value in header_values(head, "cookie") for part in value.split(";") if part.strip()})


def first_accepted(head):
    """The first media type of the Accept header: */* from URLSession, a specific type from WebKit."""
    accept = header_values(head, "accept")
    return accept[0].split(",", 1)[0].split(";", 1)[0].strip() if accept and accept[0] else "-"


class Proxy:
    def __init__(self, resolve=None, user=None, password=None, log=sys.stdout):
        self.resolve = {name.lower().rstrip("."): address for name, address in (resolve or {}).items()}
        self.user = user
        self.password = password
        self.log_file = log
        self.servers = []
        self.open_sockets = set()
        self.lock = threading.Lock()
        self.stopped = threading.Event()
        self.request_counts = {}

    def log(self, message):
        with self.lock:
            print(f"{time.time():.3f} {message}", file=self.log_file, flush=True)

    def address(self, host):
        """Where to connect for `host`, or None. Names not given with --resolve are never looked up."""
        host = host.strip("[]").rstrip(".").lower()
        try:
            return str(ipaddress.ip_address(host))
        except ValueError:
            return self.resolve.get(host)

    def track(self, connection):
        with self.lock:
            self.open_sockets.add(connection)

    def untrack(self, connection):
        with self.lock:
            self.open_sockets.discard(connection)

    def serve(self, http_port, socks_port, host="127.0.0.1"):
        """Starts listening; returns the ports, which are chosen when 0 is given."""
        ports = []
        for port, handler in ((http_port, HTTPHandler), (socks_port, SOCKSHandler)):
            server = Server((host, port), handler, self)
            self.servers.append(server)
            ports.append(server.server_address[1])
            threading.Thread(target=server.serve_forever, daemon=True).start()
        return ports

    def stop(self):
        if self.stopped.is_set():
            return
        self.stopped.set()
        for server in self.servers:
            server.shutdown()
            server.server_close()
        with self.lock:
            sockets, self.open_sockets = list(self.open_sockets), set()
        for connection in sockets:
            try:
                connection.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            connection.close()
        self.log("STOPPED")

    def tunnel(self, client, host, port, ready, failed, rest=b""):
        """Connects `client` to `host` (or serves the page for a .test name) once it is through the handshake."""
        if host.lower().endswith(".test"):
            client.sendall(ready)
            self.serve_page(client, host.lower(), rest)
            return
        address = self.address(host)
        if address is None:
            self.log(f"REFUSED {host}")
            client.sendall(failed)
            return
        try:
            upstream = socket.create_connection((address, port), timeout=15)
        except OSError as error:
            self.log(f"FAILED {host}:{port} {error}")
            client.sendall(failed)
            return
        upstream.settimeout(None)
        self.track(upstream)
        opened = time.time()
        first_data = opened if rest else None
        sent = len(rest)
        received = 0
        try:
            client.sendall(ready)
            if rest:
                upstream.sendall(rest)
            up, received, relayed_first = relay(client, upstream)
            sent += up
            first_data = first_data or relayed_first
        finally:
            self.untrack(upstream)
            upstream.close()
            waited = f"{first_data - opened:.1f} s" if first_data else "never"
            self.log(f"CLOSED {host}:{port} client {client_port(client)}: {time.time() - opened:.1f} s, {sent} up, "
                     f"{received} down, first bytes up after {waited}")

    def serve_page(self, client, host, buffered=b""):
        head, _ = read_head(client, buffered)
        path = head.split(b" ", 2)[1].decode("latin-1")
        self.log(f"PAGE {host}{path} accept={first_accepted(head)} cookies={','.join(cookie_names(head)) or '-'}")
        file = REQUESTS_FILES.get(urllib.parse.urlsplit(path).path) if host == REQUESTS_HOST else None
        if host == CONTROL_HOST:
            client.sendall(response("200 OK", f"<!DOCTYPE html><title>Stopped</title><h1>{STOPPED_TEXT}</h1>"))
            threading.Thread(target=self.stop, daemon=True).start()
        elif file:
            name, content_type, headers, body = file
            with self.lock:
                count = self.request_counts[name] = self.request_counts.get(name, 0) + 1
            cookie = f"Set-Cookie: totus-{name}-{count}=1; Path=/"
            client.sendall(response("200 OK", body, content_type, [*headers, cookie]))
        elif host == LANGUAGE_HOST:
            language = ", ".join(header_values(head, "accept-language")) or "none"
            self.log(f"LANGUAGE {language}")
            client.sendall(response("200 OK", LANGUAGE_PAGE.replace("__ACCEPT_LANGUAGE__", html.escape(language))))
        elif host in PAGES:
            client.sendall(response("200 OK", PAGES[host]))
        else:
            client.sendall(response("404 Not Found", "<!DOCTYPE html><title>Not found</title>"))


def client_port(connection):
    try:
        return connection.getpeername()[1]
    except (OSError, IndexError):
        return "?"


class Server(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True

    def __init__(self, address, handler, proxy):
        self.proxy = proxy
        super().__init__(address, handler)


class Handler(socketserver.BaseRequestHandler):
    kind = ""

    def handle(self):
        proxy = self.server.proxy
        proxy.log(f"ACCEPT {self.kind} {client_port(self.request)}")
        proxy.track(self.request)
        try:
            self.handle_client(proxy, self.request)
        except (OSError, ValueError, IndexError) as error:
            proxy.log(f"ERROR {type(self).__name__} {error}")
        finally:
            proxy.untrack(self.request)

    def handle_client(self, proxy, client):
        raise NotImplementedError


class HTTPHandler(Handler):
    kind = "http"

    def handle_client(self, proxy, client):
        head, rest = read_head(client)
        method, target, _ = head.split(b"\r\n", 1)[0].decode("latin-1").split(" ", 2)
        if method == "CONNECT":
            host, port = split_authority(target)
            proxy.log(f"HTTP CONNECT {host}:{port}")
            proxy.tunnel(client, host, port, b"HTTP/1.1 200 Connection Established\r\n\r\n",
                         b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n", rest)
            return
        url = urllib.parse.urlsplit(target)
        host, port = url.hostname or "", url.port or 80
        proxy.log(f"HTTP {method} {host}:{port}")
        path = (url.path or "/") + (f"?{url.query}" if url.query else "")
        origin = head.replace(target.encode("latin-1"), path.encode("latin-1"), 1)
        proxy.tunnel(client, host, port, b"", b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\n\r\n",
                     origin + rest)


class SOCKSHandler(Handler):
    kind = "socks"

    def handle_client(self, proxy, client):
        version, count = recv_exact(client, 2)
        if version != 5:
            raise ValueError(f"SOCKS version {version}")
        methods = recv_exact(client, count)
        if proxy.user is not None:
            if 2 not in methods:
                proxy.log("SOCKS REFUSED no username and password offered")
                client.sendall(b"\x05\xff")
                return
            client.sendall(b"\x05\x02")
            _, user_length = recv_exact(client, 2)
            user = recv_exact(client, user_length).decode("utf-8", "replace")
            password = recv_exact(client, recv_exact(client, 1)[0]).decode("utf-8", "replace")
            if (user, password) != (proxy.user, proxy.password):
                proxy.log("SOCKS REFUSED wrong username or password")
                client.sendall(b"\x01\x01")
                return
            client.sendall(b"\x01\x00")
        elif 0 not in methods:
            client.sendall(b"\x05\xff")
            return
        else:
            client.sendall(b"\x05\x00")

        _, command, _, address_type = recv_exact(client, 4)
        if address_type == 1:
            host = socket.inet_ntop(socket.AF_INET, recv_exact(client, 4))
        elif address_type == 3:
            host = recv_exact(client, recv_exact(client, 1)[0]).decode("idna")
        elif address_type == 4:
            host = socket.inet_ntop(socket.AF_INET6, recv_exact(client, 16))
        else:
            raise ValueError(f"SOCKS address type {address_type}")
        port = int.from_bytes(recv_exact(client, 2), "big")
        proxy.log(f"SOCKS CONNECT {host}:{port} ({'name' if address_type == 3 else 'address'})")
        if command != 1:
            client.sendall(b"\x05\x07\x00\x01" + bytes(6))
            return
        proxy.tunnel(client, host, port, b"\x05\x00\x00\x01" + bytes(6), b"\x05\x04\x00\x01" + bytes(6))


def parse_resolve(values):
    resolved = {}
    for value in values:
        name, separator, address = value.partition("=")
        if not separator:
            raise argparse.ArgumentTypeError(f"--resolve needs NAME=ADDRESS, not {value}")
        resolved[name] = str(ipaddress.ip_address(address))
    return resolved


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--http", type=int, default=0, help="HTTP CONNECT port")
    parser.add_argument("--socks", type=int, default=0, help="SOCKS5 port")
    parser.add_argument("--socks-user")
    parser.add_argument("--socks-password")
    parser.add_argument("--resolve", action="append", default=[], metavar="NAME=ADDRESS")
    args = parser.parse_args(argv)
    proxy = Proxy(parse_resolve(args.resolve), args.socks_user, args.socks_password)
    http_port, socks_port = proxy.serve(args.http, args.socks)
    proxy.log(f"LISTENING http={http_port} socks={socks_port}")
    try:
        proxy.stopped.wait()
    except KeyboardInterrupt:
        proxy.stop()
    return 0


if __name__ == "__main__":
    sys.exit(main())
