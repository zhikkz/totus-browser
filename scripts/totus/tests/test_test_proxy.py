# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import socket
import socketserver
import sys
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import test_proxy as subject  # noqa: E402


class EchoHandler(socketserver.BaseRequestHandler):
    def handle(self):
        while True:
            data = self.request.recv(65536)
            if not data:
                return
            self.request.sendall(data)


class Echo(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True


def socks_greeting(user=None, password=None):
    if user is None:
        return b"\x05\x01\x00"
    return b"\x05\x01\x02"


def socks_connect_name(host, port):
    encoded = host.encode()
    return b"\x05\x01\x00\x03" + bytes([len(encoded)]) + encoded + port.to_bytes(2, "big")


class ProxyTests(unittest.TestCase):
    def setUp(self):
        self.echo = Echo(("127.0.0.1", 0), EchoHandler)
        threading.Thread(target=self.echo.serve_forever, daemon=True).start()
        self.echo_port = self.echo.server_address[1]
        self.log = io.StringIO()
        self.proxy = subject.Proxy({"target.example": "127.0.0.1"}, "user", "secret", log=self.log)
        self.http_port, self.socks_port = self.proxy.serve(0, 0)

    def tearDown(self):
        self.proxy.stop()
        self.echo.shutdown()
        self.echo.server_close()

    def connect(self, port):
        connection = socket.create_connection(("127.0.0.1", port), timeout=5)
        self.addCleanup(connection.close)
        return connection

    def http_connect(self, authority):
        connection = self.connect(self.http_port)
        connection.sendall(f"CONNECT {authority} HTTP/1.1\r\nHost: {authority}\r\n\r\n".encode())
        head, rest = subject.read_head(connection)
        return connection, head, rest

    def socks_handshake(self, password="secret"):
        connection = self.connect(self.socks_port)
        connection.sendall(socks_greeting("user"))
        self.assertEqual(subject.recv_exact(connection, 2), b"\x05\x02")
        connection.sendall(b"\x01\x04user" + bytes([len(password)]) + password.encode())
        return connection, subject.recv_exact(connection, 2)

    def test_never_looks_a_name_up(self):
        with mock.patch.object(socket, "getaddrinfo", side_effect=AssertionError("DNS lookup")):
            self.assertEqual(self.proxy.address("TARGET.example."), "127.0.0.1")
            self.assertEqual(self.proxy.address("[::1]"), "::1")
            self.assertEqual(self.proxy.address("10.0.0.1"), "10.0.0.1")
            self.assertIsNone(self.proxy.address("example.org"))

    def test_http_connect_tunnels_to_a_resolved_name(self):
        connection, head, _ = self.http_connect(f"target.example:{self.echo_port}")
        self.assertTrue(head.startswith(b"HTTP/1.1 200"))

        connection.sendall(b"ping")
        self.assertEqual(subject.recv_exact(connection, 4), b"ping")
        self.assertIn(f"HTTP CONNECT target.example:{self.echo_port}", self.log.getvalue())

    def test_tunnels_log_when_they_close_with_their_byte_counts(self):
        connection, _, _ = self.http_connect(f"target.example:{self.echo_port}")
        client_port = connection.getsockname()[1]
        connection.sendall(b"ping")
        self.assertEqual(subject.recv_exact(connection, 4), b"ping")
        connection.close()

        deadline = time.time() + 5
        while "CLOSED" not in self.log.getvalue() and time.time() < deadline:
            time.sleep(0.05)
        log = self.log.getvalue()
        self.assertIn(f"ACCEPT http {client_port}", log)
        self.assertRegex(log, rf"CLOSED target\.example:{self.echo_port} client {client_port}: [0-9.]+ s, 4 up, "
                              r"4 down, first bytes up after [0-9.]+ s")

    def test_http_connect_refuses_names_it_was_not_given(self):
        _, head, _ = self.http_connect("example.org:443")

        self.assertTrue(head.startswith(b"HTTP/1.1 502"))
        self.assertIn("REFUSED example.org", self.log.getvalue())

    def test_socks_with_the_password_tunnels_by_name(self):
        connection, reply = self.socks_handshake()
        self.assertEqual(reply, b"\x01\x00")
        connection.sendall(socks_connect_name("target.example", self.echo_port))
        self.assertEqual(subject.recv_exact(connection, 10)[:2], b"\x05\x00")

        connection.sendall(b"pong")
        self.assertEqual(subject.recv_exact(connection, 4), b"pong")
        self.assertIn(f"SOCKS CONNECT target.example:{self.echo_port} (name)", self.log.getvalue())

    def test_socks_with_the_wrong_password_is_refused(self):
        _, reply = self.socks_handshake(password="wrong")

        self.assertEqual(reply, b"\x01\x01")
        self.assertIn("SOCKS REFUSED wrong username or password", self.log.getvalue())

    def test_socks_serves_the_test_pages(self):
        for host, expected in [("webrtc.totus.test", [b"RTCPeerConnection", b"WebTransport", b"srcdoc"]),
                               ("http3.totus.test", [b"nextHopProtocol", subject.HTTP3_HOST.encode()])]:
            connection, _ = self.socks_handshake()
            connection.sendall(socks_connect_name(host, 80))
            self.assertEqual(subject.recv_exact(connection, 10)[:2], b"\x05\x00")
            connection.sendall(f"GET / HTTP/1.1\r\nHost: {host}\r\n\r\n".encode())

            head, rest = subject.read_head(connection)
            self.assertTrue(head.startswith(b"HTTP/1.1 200"), host)
            while b"</html>" not in rest:
                rest += connection.recv(65536)
            for text in expected:
                self.assertIn(text, rest, host)
            self.assertNotIn(b"__HTTP3_HOST__", rest)

    def test_the_language_page_shows_and_logs_the_accept_language_header(self):
        connection, _ = self.socks_handshake()
        connection.sendall(socks_connect_name(subject.LANGUAGE_HOST, 80))
        self.assertEqual(subject.recv_exact(connection, 10)[:2], b"\x05\x00")
        connection.sendall(f"GET / HTTP/1.1\r\nHost: {subject.LANGUAGE_HOST}\r\n"
                           "Accept-Language: fr-FR,fr;q=0.9,<en>\r\n\r\n".encode())

        head, rest = subject.read_head(connection)
        while b"</html>" not in rest:
            rest += connection.recv(65536)

        self.assertTrue(head.startswith(b"HTTP/1.1 200"))
        self.assertIn(b"Header: fr-FR,fr;q=0.9,&lt;en&gt;</p>", rest)
        self.assertIn(b"new Worker", rest)
        self.assertNotIn(b"__ACCEPT_LANGUAGE__", rest)
        self.assertIn("LANGUAGE fr-FR,fr;q=0.9,<en>", self.log.getvalue())

    def test_the_requests_page_numbers_its_cookies_and_logs_the_ones_sent(self):
        def get(path, cookie=None):
            connection, _ = self.socks_handshake()
            connection.sendall(socks_connect_name("requests.totus.test", 80))
            self.assertEqual(subject.recv_exact(connection, 10)[:2], b"\x05\x00")
            extra = f"Accept: */*\r\nCookie: {cookie}\r\n" if cookie else ""
            connection.sendall(f"GET {path} HTTP/1.1\r\nHost: requests.totus.test\r\n{extra}\r\n".encode())
            head, _ = subject.read_head(connection)
            return head.decode("latin-1")

        first = get("/download.bin")
        second = get("/download.bin?again", cookie="totus-page-1=1; b=2")

        self.assertIn("Set-Cookie: totus-download-1=1; Path=/", first)
        self.assertIn("Content-Disposition: attachment", first)
        self.assertIn("Set-Cookie: totus-download-2=1; Path=/", second)
        self.assertIn("image/png", get("/image.png"))
        lines = [line.split(" ", 1)[1] for line in self.log.getvalue().splitlines() if " PAGE " in line]
        self.assertEqual(lines, ["PAGE requests.totus.test/download.bin accept=- cookies=-",
                                 "PAGE requests.totus.test/download.bin?again accept=*/* cookies=b,totus-page-1",
                                 "PAGE requests.totus.test/image.png accept=- cookies=-"])
        head = b"GET / HTTP/1.1\r\nAccept: text/html,application/xhtml+xml;q=0.9\r\nCookie: a=1; b=2\r\n\r\n"
        self.assertEqual(subject.first_accepted(head), "text/html")
        self.assertEqual(subject.cookie_names(head), ["a", "b"])

    def test_the_control_page_stops_the_proxy_and_its_tunnels(self):
        tunnel, _, _ = self.http_connect(f"target.example:{self.echo_port}")
        control = self.connect(self.http_port)
        control.sendall(b"GET http://control.totus.test/stop HTTP/1.1\r\nHost: control.totus.test\r\n\r\n")

        _, body = subject.read_head(control)
        while subject.STOPPED_TEXT.encode() not in body:
            body += control.recv(65536)
        self.assertTrue(self.proxy.stopped.wait(5))
        tunnel.settimeout(5)
        self.assertEqual(tunnel.recv(1), b"")
        deadline = time.time() + 5
        while time.time() < deadline:
            try:
                socket.create_connection(("127.0.0.1", self.http_port), timeout=1).close()
            except OSError:
                break
            time.sleep(0.1)
        else:
            self.fail("The proxy still accepts connections")
        self.assertIn("STOPPED", self.log.getvalue())

    def test_parse_resolve(self):
        self.assertEqual(subject.parse_resolve(["example.net=93.184.215.14", "v6.test=::1"]),
                         {"example.net": "93.184.215.14", "v6.test": "::1"})
        with self.assertRaises(ValueError):
            subject.parse_resolve(["example.net=not-an-address"])


if __name__ == "__main__":
    unittest.main()
