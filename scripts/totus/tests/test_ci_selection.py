# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import ci_selection as subject  # noqa: E402

SCENARIOS = "XCUITests/TotusTrafficScenarioTests"
ONBOARDING = "XCUITests/TotusOnboardingTextTests"
TOTUS_ONLY = ("-only-testing:ClientTests/TotusProfileTests -only-testing:ClientTests/TotusProxyTests "
              "-only-testing:ClientTests/BaseCoordinatorTests/testRefusesAccountRoutes")

TOTUS_TESTS = """
final class TotusProfileTests: XCTestCase {
    func testName() {}
}

@MainActor
final class TotusProxyTests: TabManagerTestsBase {
#if TOTUS
    func testInsideTheTotusClass() {}
#endif
}

final class TotusLocalServer: NSObject {}
"""

UPSTREAM_TESTS = """
final class BaseCoordinatorTests: XCTestCase {
    func testUpstream() {}
#if TOTUS
    func testRefusesAccountRoutes() {}
#endif
}
"""

SWIFT_TESTING_TESTS = """
import Testing

@Suite("CookiesClearable")
struct CookiesClearableTests {
    @Test
    func clearsOnlyCookies() async {}
}
"""

SCENARIO_TESTS = """
final class TotusTrafficScenarioTests: XCTestCase {
    func test1BrowsePublicPages() throws {}
    func test5DeveloperTools() throws {}
    func test7TrackerBlocking() throws {}
    func test9Proxy() throws {}
}
"""

LOG = """
Test Suite 'TotusProfileTests' started at 2026-12-14 09:41:00.000.
Test Case '-[ClientTests.TotusProfileTests testName]' started.
Test Case '-[ClientTests.TotusProfileTests testName]' passed (0.010 seconds).
Test Case '-[ClientTests.TotusProxyTests testInsideTheTotusClass]' failed (1.000 seconds).
Test case 'BaseCoordinatorTests.testRefusesAccountRoutes()' skipped on 'Clone 1 of iPhone' (0.001 seconds)
"""


class CISelectionTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name) / "ClientTests"
        (self.root / "Totus").mkdir(parents=True)
        (self.root / "Totus" / "TotusProfileTests.swift").write_text(TOTUS_TESTS)
        (self.root / "BaseCoordinatorTests.swift").write_text(UPSTREAM_TESTS)
        (self.root / "ClearablesTests.swift").write_text(SWIFT_TESTING_TESTS)
        self.ui_root = Path(self.directory.name) / "XCUITests"
        (self.ui_root / "Totus").mkdir(parents=True)
        (self.ui_root / "Totus" / "TotusTrafficScenarioTests.swift").write_text(SCENARIO_TESTS)

    def tearDown(self):
        self.directory.cleanup()

    def run_main(self, *argv):
        output, errors = io.StringIO(), io.StringIO()
        with redirect_stdout(output), redirect_stderr(errors):
            status = subject.main([*argv, "--scenarios", SCENARIOS, "--onboarding", ONBOARDING], root=self.root,
                                  ui_root=self.ui_root)
        return status, dict(line.split("=", 1) for line in output.getvalue().splitlines()), errors.getvalue()

    def test_quick_runs_totus_s_own_client_tests_and_nothing_else(self):
        status, outputs, _ = self.run_main("--tier", "quick", "--client-tests", "all", "--ui-tests", "all")

        self.assertEqual(status, 0)
        self.assertEqual(outputs, {
            "client_tests": TOTUS_ONLY,
            "client_step": "Run Totus ClientTests",
            "ui_build": "false",
            "ui_run": "false",
            "ui_launch": "false",
            "ui_tests": "",
            "ui_expect": "",
            "ui_proxy": "false",
            "ua_devices": "",
        })

    def test_full_runs_everything_whatever_the_options_say(self):
        status, outputs, _ = self.run_main("--tier", "full", "--client-tests", "none", "--user-agent", "ipad")

        self.assertEqual(status, 0)
        self.assertEqual(outputs, {
            "client_tests": "-only-testing:ClientTests",
            "client_step": "Run ClientTests",
            "ui_build": "true",
            "ui_run": "true",
            "ui_launch": "true",
            "ui_tests": f"-only-testing:{ONBOARDING} -only-testing:{SCENARIOS}",
            "ui_expect": "example.com www.wikipedia.org",
            "ui_proxy": "true",
            "ua_devices": "iphone ipad",
        })

    def test_targeted_without_options_is_the_quick_tier(self):
        self.assertEqual(self.run_main("--tier", "targeted")[1], self.run_main("--tier", "quick")[1])

    def test_targeted_none_skips_each_part(self):
        status, outputs, _ = self.run_main("--tier", "targeted", "--client-tests", "none", "--ui-tests", "none",
                                           "--user-agent", "none")

        self.assertEqual(status, 0)
        self.assertEqual(outputs["client_tests"], "")
        self.assertEqual(outputs["client_step"], "")
        self.assertEqual(outputs["ui_build"], "false")
        self.assertEqual(outputs["ui_run"], "false")
        self.assertEqual(outputs["ua_devices"], "")

    def test_targeted_all_client_tests_count_as_a_full_client_tests_run(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--client-tests", "all")

        self.assertEqual(outputs["client_tests"], "-only-testing:ClientTests")
        self.assertEqual(outputs["client_step"], "Run ClientTests")

    def test_targeted_client_tests(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--client-tests",
                                      "TotusProfileTests, ClientTests/BaseCoordinatorTests/testUpstream()")

        self.assertEqual(outputs["client_tests"],
                         "-only-testing:ClientTests/TotusProfileTests "
                         "-only-testing:ClientTests/BaseCoordinatorTests/testUpstream")
        self.assertEqual(outputs["client_step"], "Run selected ClientTests")

    def test_totus_and_named_client_tests(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--client-tests",
                                      "totus BaseCoordinatorTests TotusProxyTests")

        self.assertEqual(outputs["client_tests"], f"{TOTUS_ONLY} -only-testing:ClientTests/BaseCoordinatorTests")
        self.assertEqual(outputs["client_step"], "Run selected ClientTests")

    def test_swift_testing_suites_and_tests(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--client-tests",
                                      "CookiesClearableTests CookiesClearableTests/clearsOnlyCookies()")

        self.assertEqual(outputs["client_tests"],
                         "-only-testing:ClientTests/CookiesClearableTests "
                         "-only-testing:ClientTests/CookiesClearableTests/clearsOnlyCookies()")

    def test_one_scenario_without_the_launches(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--client-tests", "none", "--ui-tests", "test9Proxy")

        self.assertEqual(outputs["ui_build"], "true")
        self.assertEqual(outputs["ui_run"], "true")
        self.assertEqual(outputs["ui_launch"], "false")
        self.assertEqual(outputs["ui_tests"], f"-only-testing:{SCENARIOS}/test9Proxy")
        self.assertEqual(outputs["ui_expect"], "")
        self.assertEqual(outputs["ui_proxy"], "true")

    def test_scenarios_expect_the_hosts_they_look_up(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--ui-tests", "test7TrackerBlocking")
        self.assertEqual(outputs["ui_expect"], "www.wikipedia.org")

        _, outputs, _ = self.run_main("--tier", "targeted", "--ui-tests", "test7TrackerBlocking test1BrowsePublicPages")
        self.assertEqual(outputs["ui_expect"], "www.wikipedia.org example.com")

        _, outputs, _ = self.run_main("--tier", "targeted", "--ui-tests", "test5DeveloperTools")
        self.assertEqual(outputs["ui_expect"], "example.com")

    def test_launches_and_onboarding_without_the_proxy(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--ui-tests", "launch onboarding test1BrowsePublicPages")

        self.assertEqual(outputs["ui_launch"], "true")
        self.assertEqual(outputs["ui_tests"],
                         f"-only-testing:{ONBOARDING} -only-testing:{SCENARIOS}/test1BrowsePublicPages")
        self.assertEqual(outputs["ui_proxy"], "false")
        self.assertEqual(outputs["ui_expect"], "example.com www.wikipedia.org")

    def test_only_the_launches(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--ui-tests", "launch")

        self.assertEqual(outputs["ui_run"], "true")
        self.assertEqual(outputs["ui_tests"], "")

    def test_one_device_and_the_site_checks_build_the_ui_tests(self):
        _, outputs, _ = self.run_main("--tier", "targeted", "--user-agent", "ipad")
        self.assertEqual(outputs["ua_devices"], "ipad")
        self.assertEqual(outputs["ui_build"], "true")
        self.assertEqual(outputs["ui_run"], "false")

        _, outputs, _ = self.run_main("--tier", "quick", "--site-checks", "true")
        self.assertEqual(outputs["ui_build"], "true")

    def test_names_it_does_not_take(self):
        for argv in (("--client-tests", "Totus; rm -rf /"), ("--client-tests", "A/b/c"),
                     ("--ui-tests", "proxy"), ("--ui-tests", "all test9Proxy"), ("--user-agent", "ipod"),
                     ("--client-tests", "all totus"), ("--client-tests", "TotusProfileTest"),
                     ("--client-tests", "TotusProfileTests/testNames"), ("--ui-tests", "test9proxy")):
            with self.subTest(argv=argv):
                status, outputs, errors = self.run_main("--tier", "targeted", *argv)
                self.assertEqual(status, 2)
                self.assertEqual(outputs, {})
                self.assertIn("::error title=Test selection::", errors)
        self.assertIn("all and none stand alone", self.run_main("--tier", "targeted", "--client-tests", "all totus")[2])

    def test_names_that_ran_no_test(self):
        selected = ["-only-testing:ClientTests/TotusProfileTests", "-only-testing:ClientTests/TotusProxyTests",
                    "-only-testing:ClientTests/BaseCoordinatorTests/testRefusesAccountRoutes",
                    "-only-testing:ClientTests/BaseCoordinatorTests/testUpstream",
                    "-only-testing:ClientTests/TotusMissingTests"]

        self.assertEqual(subject.not_run(selected, LOG),
                         ["ClientTests/BaseCoordinatorTests/testUpstream", "ClientTests/TotusMissingTests"])
        self.assertEqual(subject.not_run(["-only-testing:ClientTests"], LOG), [])
        self.assertEqual(subject.not_run(["-only-testing:ClientTests"], "** TEST SUCCEEDED **"), ["ClientTests"])

    def test_names_that_ran_a_swift_testing_test_or_started_one(self):
        log = ("Test case 'CookiesClearableTests/clearsOnlyCookies()' passed on 'iPhone' (0.001 seconds)\n"
               "Test Case '-[ClientTests.TabTests testCrash]' started.\n"
               "Restarting after unexpected exit, crash, or test timeout in TabTests.testCrash()\n")
        selected = ["-only-testing:ClientTests/CookiesClearableTests",
                    "-only-testing:ClientTests/CookiesClearableTests/clearsOnlyCookies()",
                    "-only-testing:ClientTests/TabTests/testCrash", "-only-testing:ClientTests/TabTests/testOther"]

        self.assertEqual(subject.not_run(selected, log), ["ClientTests/TabTests/testOther"])

    def test_main_checks_the_names_ran(self):
        log = self.root / "test.log"
        log.write_text(LOG)
        output = io.StringIO()
        with redirect_stdout(output):
            passed = subject.main(["--ran", str(log), "--selected=-only-testing:ClientTests/TotusProfileTests"])
            failed = subject.main(["--ran", str(log),
                                   "--selected=-only-testing:ClientTests/TotusProfileTests -only-testing:ClientTests/X"])
            no_log = subject.main(["--ran", str(self.root / "none.log"), "--selected=-only-testing:ClientTests"])

        self.assertEqual((passed, failed, no_log), (0, 1, 1))
        self.assertIn("::error title=Test selection::ClientTests/X ran no test", output.getvalue())

    def test_the_repository_declares_the_scenarios_and_hosts(self):
        declared = subject.scenario_tests(SCENARIOS)
        sources = "".join(path.read_text() for path in subject.UI_SOURCES.rglob("TotusTrafficScenarioTests.swift"))
        trackers = (Path(subject.__file__).parent / "pages" / "trackers.txt").read_text()
        for scenario, hosts in subject.SCENARIO_HOSTS.items():
            self.assertIn(scenario, declared)
            for host in hosts:
                self.assertTrue(host in sources or host in trackers, host)
        self.assertIn(subject.PROXY_SCENARIO, declared)

    def test_the_repository_has_the_block_list_tests(self):
        arguments, _ = subject.client_tests("totus TPStatsBlocklistsTests RemoteDataTypeTests", "totus")
        self.assertIn("-only-testing:ClientTests/TPStatsBlocklistsTests", arguments)

    def test_the_repository_has_totus_client_tests(self):
        tests = subject.totus_client_tests()
        self.assertIn("TotusProfileManagerTests", tests)
        self.assertIn("BaseCoordinatorTests/testFindAndHandle_refusesAccountRoutes", tests)
        self.assertFalse([test for test in tests if test.startswith("TotusLocal")])


if __name__ == "__main__":
    unittest.main()
