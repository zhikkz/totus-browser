#!/usr/bin/env python3
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

"""Serves a page that reports the browser's User-Agent, so CI can compare Totus with Safari.

GET /page/<label>    records the User-Agent request header under <label> as a new visit and returns a page that
                     reports navigator.userAgent and navigator.platform back to /report/<label> with the visit's
                     number
GET /report/<label>  records what the page saw, on the visit it names (the latest visit if it names none). A
                     request the app makes for the page outside its web views (to find the site's icon) is a
                     visit the page never reports on.
GET /attempt/<device> marks where a run of the test on <device> (iphone or ipad) starts. xcodebuild runs a failed
                     test again, and the earlier runs' visits stay in the results.
GET /results         returns every visit as JSON: {label: [{"header", "js", "platform"}, ...]}

Usage: ua_echo_server.py PORT RESULTS.json
Every change is also written to RESULTS.json, which also has the marks under ATTEMPTS:
{device: {"runs": N, "starts": {label: number of visits before the last run}}}. Every request but /results, which
the UI test polls, is logged to stderr with its UTC time.
"""

import html
import json
import re
import sys
import threading
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

LABEL = re.compile(r"^[a-z0-9-]{1,40}$")
DEVICE = re.compile(r"^[a-z0-9]{1,20}$")
# Not a valid label, so it cannot clash with one.
ATTEMPTS = "_attempts"

PAGE = """<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<title>User-Agent {label}</title>
</head>
<body>
<p id="ua"></p>
<p><a href="/page/{label}">{label}</a></p>
<script>
document.getElementById("ua").textContent = navigator.userAgent;
new Image().src = "/report/{label}?visit={visit}&ua=" + encodeURIComponent(navigator.userAgent)
    + "&platform=" + encodeURIComponent(navigator.platform) + "&t=" + Date.now();
</script>
</body>
</html>
"""


class Results:
    def __init__(self, path):
        self.path = path
        self.lock = threading.Lock()
        self.visits = {}
        self.attempts = {}

    def start_attempt(self, device):
        """Marks the start of a run of the test on `device`: its Safari and Totus visits so far belong to earlier runs."""
        with self.lock:
            runs = self.attempts.get(device, {}).get("runs", 0) + 1
            starts = {label: len(self.visits.get(label, [])) for label in (f"{device}-safari", f"{device}-totus")}
            self.attempts[device] = {"runs": runs, "starts": starts}
            self._save()

    def visit(self, label, header):
        """Records a visit and returns its number, counted from 1 for each label."""
        with self.lock:
            visits = self.visits.setdefault(label, [])
            visits.append({"header": header})
            self._save()
            return len(visits)

    def report(self, label, user_agent, platform, number=None):
        with self.lock:
            visits = self.visits.setdefault(label, [])
            if number is not None and 1 <= number <= len(visits):
                visit = visits[number - 1]
            else:
                if not visits or "js" in visits[-1]:
                    visits.append({})
                visit = visits[-1]
            visit.update({"js": user_agent, "platform": platform})
            self._save()

    def snapshot(self):
        with self.lock:
            return json.dumps(self.visits, indent=2, sort_keys=True)

    def _save(self):
        saved = dict(self.visits)
        if self.attempts:
            saved[ATTEMPTS] = self.attempts
        with open(self.path, "w", encoding="utf-8") as file:
            file.write(json.dumps(saved, indent=2, sort_keys=True))


def make_handler(results):
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            url = urlsplit(self.path)
            parts = url.path.strip("/").split("/")
            if parts == ["results"]:
                self._send(200, "application/json", results.snapshot())
            elif len(parts) == 2 and parts[0] == "page" and LABEL.match(parts[1]):
                number = results.visit(parts[1], self.headers.get("User-Agent", ""))
                self._send(200, "text/html; charset=utf-8", PAGE.format(label=html.escape(parts[1]), visit=number))
            elif len(parts) == 2 and parts[0] == "report" and LABEL.match(parts[1]):
                query = parse_qs(url.query)
                number = query.get("visit", [""])[0]
                results.report(parts[1], query.get("ua", [""])[0], query.get("platform", [""])[0],
                               int(number) if number.isdigit() else None)
                self._send(204, "text/plain", "")
            elif len(parts) == 2 and parts[0] == "attempt" and DEVICE.match(parts[1]):
                results.start_attempt(parts[1])
                self._send(204, "text/plain", "")
            else:
                self._send(404, "text/plain", "not found")

        def _send(self, status, content_type, body):
            data = body.encode("utf-8")
            self.send_response(status)
            self.send_header("Content-Type", content_type)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, format, *args):
            if urlsplit(self.path).path == "/results":
                return
            time = datetime.now(timezone.utc).strftime("%H:%M:%S.%f")[:-3]
            sys.stderr.write("%s %s %s\n" % (time, self.address_string(), format % args))

    return Handler


def main(argv):
    if len(argv) != 3:
        print(__doc__, file=sys.stderr)
        return 2
    results = Results(argv[2])
    results._save()
    server = ThreadingHTTPServer(("127.0.0.1", int(argv[1])), make_handler(results))
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
