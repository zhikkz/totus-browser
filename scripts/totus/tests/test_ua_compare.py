# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import json
import os
import sys
import tempfile
import threading
import types
import unittest
import urllib.error
import urllib.parse
import urllib.request
from contextlib import redirect_stderr, redirect_stdout
from http.server import ThreadingHTTPServer
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import ua_compare as subject  # noqa: E402
import ua_echo_server as server  # noqa: E402

TAIL = "AppleWebKit/605.1.15 (KHTML, like Gecko)"
IPHONE = f"Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) {TAIL} Version/27.1 Mobile/15E148 Safari/604.1"
IPAD = f"Mozilla/5.0 (iPad; CPU OS 18_7 like Mac OS X) {TAIL} Version/27.1 Mobile/15E148 Safari/604.1"
DESKTOP = f"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) {TAIL} Version/27.1 Safari/605.1.15"
FIRST_IPAD_SAFARI_LOAD = DESKTOP.replace("Safari/605.1.15", "Mobile/15E148 Safari/604.1")


def visit(user_agent, platform):
    return {"header": user_agent, "js": user_agent, "platform": platform}


def matching_results():
    return {
        "iphone-safari": [visit(IPHONE, "iPhone"), visit(IPHONE, "iPhone"), visit(DESKTOP, "MacIntel")],
        "iphone-totus": [visit(IPHONE, "iPhone"), visit(DESKTOP, "MacIntel")],
        "ipad-safari": [visit(FIRST_IPAD_SAFARI_LOAD, "MacIntel"), visit(DESKTOP, "MacIntel"), visit(IPAD, "iPad")],
        "ipad-totus": [visit(DESKTOP, "MacIntel"), visit(IPAD, "iPad")],
    }


class CompareTests(unittest.TestCase):
    def failures(self, results):
        return subject.compare(results)[1]

    def test_matching_user_agents_pass(self):
        self.assertEqual(self.failures(matching_results()), [])

    def test_firefox_token_fails(self):
        results = matching_results()
        results["iphone-totus"][0] = visit(IPHONE.replace("Version/27.1", "FxiOS/0.1.0 Version/27.1"), "iPhone")
        failures = self.failures(results)
        self.assertIn("iphone-totus #1 has no Firefox token", failures)
        self.assertIn("iPhone: Totus = Safari", failures)

    def test_header_differing_from_script_fails(self):
        results = matching_results()
        results["ipad-totus"][0]["js"] = IPAD
        self.assertIn("ipad-totus #1 header = navigator.userAgent", self.failures(results))

    def test_platform_difference_fails(self):
        results = matching_results()
        results["iphone-totus"][1] = visit(DESKTOP, "iPhone")
        self.assertEqual(self.failures(results), ["iPhone desktop site: Totus = Safari's desktop site"])

    def test_desktop_site_must_match_safaris_on_the_same_simulator_version_included(self):
        results = matching_results()
        results["iphone-safari"][-1] = visit(DESKTOP.replace("Version/27.1", "Version/27.0.1"), "MacIntel")
        self.assertEqual(self.failures(results), ["iPhone desktop site: Totus = Safari's desktop site"])

    def test_ipad_mobile_site_must_match_safaris_mobile_site(self):
        results = matching_results()
        results["ipad-totus"][1] = visit(IPHONE, "iPhone")
        self.assertEqual(self.failures(results), ["iPad mobile site: Totus = Safari's mobile site"])

    def test_reloads_before_the_switch_are_ignored(self):
        results = matching_results()
        results["iphone-totus"].insert(1, visit(IPHONE, "iPhone"))
        results["ipad-totus"].insert(1, visit(DESKTOP, "MacIntel"))
        self.assertEqual(self.failures(results), [])

        results["ipad-totus"].append(visit(DESKTOP, "MacIntel"))
        self.assertEqual(self.failures(results), ["iPad mobile site: Totus = Safari's mobile site"])

    def test_only_safaris_last_visit_of_each_form_counts(self):
        results = matching_results()
        results["ipad-safari"] = [visit(DESKTOP, "MacIntel"), visit(FIRST_IPAD_SAFARI_LOAD, "MacIntel"),
                                  visit(IPAD, "iPad")]
        self.assertEqual(self.failures(results), ["iPad: Totus = Safari"])

    def test_safari_must_be_asked_for_the_other_site(self):
        results = matching_results()
        results["iphone-safari"] = results["iphone-safari"][:2]
        self.assertEqual(self.failures(results), ["iphone-safari visited"])

    def test_missing_visit_fails(self):
        results = matching_results()
        results["ipad-totus"] = results["ipad-totus"][:1]
        self.assertEqual(self.failures(results), ["ipad-totus visited"])

    def test_one_default_safari_visit_is_not_enough(self):
        results = matching_results()
        results["ipad-safari"] = results["ipad-safari"][1:]
        self.assertEqual(self.failures(results), ["ipad-safari visited"])

    def test_visit_without_script_report_is_incomplete(self):
        results = matching_results()
        results["iphone-safari"][0] = {"header": IPHONE}
        self.assertEqual(self.failures(results), ["iphone-safari visited"])

    def test_app_requests_without_a_report_must_send_one_of_safaris_user_agents(self):
        results = matching_results()
        results["ipad-totus"].insert(1, {"header": IPAD})
        self.assertEqual(self.failures(results), [])

        results["ipad-totus"].insert(1, {"header": "Totus/0.1 CFNetwork"})
        self.assertEqual(self.failures(results),
                         ["ipad-totus request #1 without a page report sends one of Safari's User-Agents"])

    def test_only_the_last_run_of_the_test_counts(self):
        # Run 49192412040 on iPad: the first run's Totus page loaded only once the test asked for the mobile site,
        # the second found Safari still on the mobile site, the third passed.
        results = matching_results()
        results["ipad-safari"] = [visit(DESKTOP, "MacIntel"), visit(DESKTOP, "MacIntel"), visit(IPAD, "iPad"),
                                  visit(IPAD, "iPad"), visit(IPAD, "iPad"),
                                  visit(FIRST_IPAD_SAFARI_LOAD, "MacIntel"), visit(DESKTOP, "MacIntel"),
                                  {"header": DESKTOP}, visit(IPAD, "iPad")]
        results["ipad-totus"] = [{"header": DESKTOP}, {"header": DESKTOP}, visit(IPAD, "iPad"),
                                 visit(DESKTOP, "MacIntel"), visit(IPAD, "iPad"),
                                 visit(DESKTOP, "MacIntel"), visit(IPAD, "iPad")]
        self.assertEqual(self.failures(results), ["iPad: Totus = Safari"])

        results[subject.ATTEMPTS] = {"ipad": {"runs": 3, "starts": {"ipad-safari": 5, "ipad-totus": 5}}}
        rows, failures = subject.compare(results)
        self.assertEqual(failures, [])
        self.assertIn(("ipad test runs", "note", "3 runs; the visits of the last are checked"), rows)

    def test_a_single_run_adds_no_note(self):
        results = matching_results()
        results[subject.ATTEMPTS] = {"iphone": {"runs": 1, "starts": {"iphone-safari": 0, "iphone-totus": 0}}}
        rows, failures = subject.compare(results)
        self.assertEqual(failures, [])
        self.assertFalse([row for row in rows if row[1] == "note"])

    def test_main_writes_summary_and_exit_code(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "results.json"
            summary = Path(directory) / "summary.md"
            path.write_text(json.dumps(matching_results()))
            with redirect_stdout(io.StringIO()):
                self.assertEqual(subject.main(["ua_compare.py", str(path), "--summary", str(summary)]), 0)
            self.assertIn("| iPhone: Totus = Safari | pass |", summary.read_text())
            path.write_text(json.dumps({}))
            with redirect_stdout(io.StringIO()):
                self.assertEqual(subject.main(["ua_compare.py", str(path)]), 1)


    def test_only_the_named_devices_are_checked(self):
        results = matching_results()
        del results["ipad-safari"], results["ipad-totus"]
        self.assertEqual(subject.compare(results, ("iphone",))[1], [])
        self.assertTrue(subject.compare(results)[1])

    def test_main_checks_the_devices_it_is_given(self):
        results = matching_results()
        del results["iphone-safari"], results["iphone-totus"]
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "results.json"
            path.write_text(json.dumps(results))
            with redirect_stdout(io.StringIO()) as output:
                self.assertEqual(subject.main(["ua_compare.py", "--devices", "ipad", str(path)]), 0)
            self.assertNotIn("iPhone", output.getvalue())
            with redirect_stdout(io.StringIO()):
                self.assertEqual(subject.main(["ua_compare.py", str(path), "--devices", "iphone ipad"]), 1)
            with redirect_stderr(io.StringIO()):
                self.assertEqual(subject.main(["ua_compare.py", str(path), "--devices", "ipod"]), 2)
                self.assertEqual(subject.main(["ua_compare.py", str(path), "--devices", ""]), 2)


class EchoServerLogTests(unittest.TestCase):
    def log(self, path):
        request = types.SimpleNamespace(path=path, address_string=lambda: "127.0.0.1")
        output = io.StringIO()
        with redirect_stderr(output):
            server.make_handler(server.Results(os.devnull)).log_message(request, "%s", f"GET {path} 200")
        return output.getvalue()

    def test_logsEachRequestWithItsTime(self):
        self.assertRegex(self.log("/page/iphone-safari"),
                         r"^\d\d:\d\d:\d\d\.\d{3} 127\.0\.0\.1 GET /page/iphone-safari 200\n$")

    def test_leavesOutThePolledResults(self):
        self.assertEqual(self.log("/results"), "")
        self.assertEqual(self.log("/results?x=1"), "")


class EchoServerTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.path = Path(self.directory.name) / "results.json"
        handler = server.make_handler(server.Results(str(self.path)))
        handler.log_message = lambda *args: None
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.base = f"http://127.0.0.1:{self.server.server_address[1]}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.directory.cleanup()

    def get(self, path, user_agent="test-agent"):
        request = urllib.request.Request(self.base + path, headers={"User-Agent": user_agent})
        with urllib.request.urlopen(request) as response:
            return response.read().decode()

    def test_page_and_report_make_one_visit(self):
        page = self.get("/page/iphone-safari", IPHONE)
        self.assertIn('"/report/iphone-safari?visit=1&ua="', page)
        self.get("/report/iphone-safari?visit=1&ua=" + urllib.parse.quote(IPHONE) + "&platform=iPhone")

        results = json.loads(self.get("/results"))
        self.assertEqual(results, {"iphone-safari": [visit(IPHONE, "iPhone")]})
        self.assertEqual(json.loads(self.path.read_text()), results)

    def test_second_page_load_is_a_second_visit(self):
        for user_agent, platform in ((IPHONE, "iPhone"), (DESKTOP, "MacIntel")):
            self.get("/page/iphone-totus", user_agent)
            self.get("/report/iphone-totus?ua=" + urllib.parse.quote(user_agent) + "&platform=" + platform)

        visits = json.loads(self.get("/results"))["iphone-totus"]
        self.assertEqual(visits, [visit(IPHONE, "iPhone"), visit(DESKTOP, "MacIntel")])

    def test_report_goes_to_the_visit_that_served_the_page(self):
        self.get("/page/ipad-totus", DESKTOP)
        self.get("/page/ipad-totus", IPAD)
        self.get("/report/ipad-totus?visit=1&ua=" + urllib.parse.quote(DESKTOP) + "&platform=MacIntel")

        visits = json.loads(self.get("/results"))["ipad-totus"]
        self.assertEqual(visits, [visit(DESKTOP, "MacIntel"), {"header": IPAD}])

    def test_attempt_marks_where_the_runs_visits_start(self):
        self.get("/page/ipad-safari", DESKTOP)
        self.get("/page/ipad-safari", DESKTOP)
        self.get("/attempt/ipad")
        self.get("/page/ipad-totus", DESKTOP)
        self.get("/attempt/ipad")

        saved = json.loads(self.path.read_text())
        self.assertEqual(saved[server.ATTEMPTS],
                         {"ipad": {"runs": 2, "starts": {"ipad-safari": 2, "ipad-totus": 1}}})
        self.assertNotIn(server.ATTEMPTS, json.loads(self.get("/results")))

    def test_unknown_paths_and_labels_are_not_found(self):
        for path in ("/favicon.ico", "/page/Bad_Label", "/page/a/b", "/attempt/Bad_Device"):
            with self.assertRaises(urllib.error.HTTPError) as context:
                self.get(path)
            self.assertEqual(context.exception.code, 404)


if __name__ == "__main__":
    unittest.main()
