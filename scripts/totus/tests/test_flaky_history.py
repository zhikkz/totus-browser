# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import io
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import flaky_history as subject  # noqa: E402

REPO = "owner/repo"
COMMIT = "b" * 40
RUN_LINK = "https://github.com/owner/repo/actions/runs/1"


class FakeGitHub:
    """Runs newest first; each run is (id, created_at, test step conclusion, flagged annotations[, test step])."""

    def __init__(self, runs, fixes=None, test_step=subject.TEST_STEP):
        self.responses = {}
        listed = [{"id": run[0], "created_at": run[1]} for run in runs]
        for page in range(1, len(listed) // subject.RUNS_PAGE + 2):
            path = (f"repos/{REPO}/actions/workflows/totus-ci.yml/runs?branch=main&status=completed"
                    f"&per_page={subject.RUNS_PAGE}&page={page}")
            start = (page - 1) * subject.RUNS_PAGE
            self.responses[path] = {"workflow_runs": listed[start:start + subject.RUNS_PAGE]}
        for run_id, _, conclusion, annotations, *step in runs:
            steps = [{"name": "Build", "conclusion": "success"}]
            if conclusion:
                steps.append({"name": step[0] if step else test_step, "conclusion": conclusion})
            self.responses[f"repos/{REPO}/actions/runs/{run_id}/jobs?per_page=100"] = {
                "jobs": [{"id": run_id * 10, "steps": steps}]}
            self.responses[f"repos/{REPO}/check-runs/{run_id * 10}/annotations?per_page=100"] = annotations
        for commit, date in (fixes or {}).items():
            self.responses[f"repos/{REPO}/commits/{commit}"] = {"commit": {"committer": {"date": date}}}

    def get(self, path):
        return self.responses[path]


def flaky(message, title=subject.FLAKY_TITLE):
    return {"title": title, "message": message, "annotation_level": "warning"}


class FlakyHistoryTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.folder = Path(self.directory.name)
        self.flagged = self.folder / "flagged.txt"
        self.known = self.folder / "known.txt"
        self.upstream = self.folder / "upstream.txt"
        self.fixed = self.folder / "fixed.txt"
        for path in (self.flagged, self.known, self.upstream, self.fixed):
            path.write_text("")

    def tearDown(self):
        self.directory.cleanup()

    def run_main(self, github, *extra):
        output = io.StringIO()
        markdown = self.folder / "summary.md"
        with redirect_stdout(output):
            status = subject.main([str(self.flagged), "--repo", REPO, "--branch", "main", "--run-id", "99",
                                   "--markdown", str(markdown), "--known", str(self.known),
                                   "--upstream-flaky", str(self.upstream), "--fixed", str(self.fixed),
                                   "--tests", str(self.folder), *extra],
                                  get=github.get)
        return status, output.getvalue(), markdown.read_text()

    def test_warns_for_each_flagged_test(self):
        self.flagged.write_text("A/testB()\tfailed, then passed on xcodebuild's retry\n")
        self.upstream.write_text(f"C/testD() | {COMMIT} | {RUN_LINK} | 2026-12-08 | flaky upstream\n")
        with self.flagged.open("a") as handle:
            handle.write("C/testD()\tpassed when run on its own\n")

        status, output, markdown = self.run_main(FakeGitHub([]))

        self.assertEqual(status, 0)
        self.assertIn("::warning title=Flaky test::A/testB(): failed, then passed on xcodebuild's retry", output)
        self.assertIn("::warning title=Upstream flaky test::C/testD(): passed when run on its own", output)
        self.assertIn("| `C/testD()` | passed when run on its own | upstream |", markdown)
        self.assertIn("| `A/testB()` | 1 |", markdown)
        self.assertNotIn("| `C/testD()` | 1 |", markdown)

    def test_three_flags_in_ten_runs_need_a_control_run(self):
        self.flagged.write_text("A/testB()\tpassed when run on its own\n")
        github = FakeGitHub([
            (99, "2026-12-09T03:00:00Z", "success", []),
            (98, "2026-12-09T02:00:00Z", "success", [flaky("A/testB(): failed, then passed on xcodebuild's retry")]),
            (97, "2026-12-09T01:00:00Z", None, [flaky("A/testB(): never ran tests")]),
            (96, "2026-12-08T23:00:00Z", "failure",
             [flaky("A/testB failed in the full run and passed when run on its own"),
              flaky("X/testY(): something", title="Other")]),
        ])

        status, output, markdown = self.run_main(github)

        self.assertEqual(status, 1)
        self.assertIn("Flagged in the last 3 runs:", output)
        self.assertIn("::error title=Flaky test needs a control run::A/testB() was flagged in 3 of 3 runs", output)
        self.assertIn(":x: `A/testB()` was flagged in 3 of 3 runs", markdown)

    def test_runs_of_some_of_the_client_tests_do_not_count(self):
        self.flagged.write_text("A/testB()\tpassed when run on its own\n")
        github = FakeGitHub([(n, f"2026-12-09T0{n - 90}:00:00Z", "success", [flaky("A/testB(): x")])
                             for n in (98, 97, 96)], test_step="Run Totus ClientTests")

        status, output, _ = self.run_main(github)

        self.assertEqual(status, 0)
        self.assertIn("Flagged in the last 1 runs:", output)

    def test_full_runs_are_found_past_runs_of_some_of_the_client_tests(self):
        quick = [(n, "2026-12-10T00:00:00Z", "success", [], "Run Totus ClientTests") for n in range(400, 150, -1)]
        full = [(n, "2026-12-09T00:00:00Z", "success", [flaky("A/testB(): x")]) for n in (98, 97)]
        self.flagged.write_text("A/testB()\tpassed when run on its own\n")

        status, output, _ = self.run_main(FakeGitHub(quick + full))

        self.assertEqual(status, 1)
        self.assertIn("Flagged in the last 3 runs:", output)
        self.assertIn("A/testB() was flagged in 3 of 3 runs", output)

    def test_earlier_runs_reads_a_limited_number_of_runs(self):
        quick = [(n, "2026-12-10T00:00:00Z", "success", [], "Run Totus ClientTests") for n in range(400, 150, -1)]
        full = [(n, "2026-12-09T00:00:00Z", "success", []) for n in (98, 97)]
        github = FakeGitHub(quick + full)

        self.assertEqual([run["id"] for run, _ in subject.earlier_runs(github.get, REPO, "main", 1, 9)], [98, 97])
        self.assertEqual(subject.earlier_runs(github.get, REPO, "main", 1, 9, limit=200), [])

    def test_earlier_runs_counts_a_run_once_when_the_pages_shift(self):
        runs = [(n, "2026-12-10T00:00:00Z", "success", [flaky("A/testB(): x")]) for n in range(300, 200, -1)]
        github = FakeGitHub(runs + [(n, "2026-12-09T00:00:00Z", "success", []) for n in (150, 149)])
        page = (f"repos/{REPO}/actions/workflows/totus-ci.yml/runs?branch=main&status=completed"
                f"&per_page={subject.RUNS_PAGE}&page=2")
        github.responses[page]["workflow_runs"].insert(0, {"id": 201, "created_at": "2026-12-10T00:00:00Z"})

        found = [run["id"] for run, _ in subject.earlier_runs(github.get, REPO, "main", 1, 200)]

        self.assertEqual(found, list(range(300, 200, -1)) + [150, 149])

    def test_a_partial_run_counts_the_tests_it_flagged_with_the_earlier_runs(self):
        self.flagged.write_text("A/testB()\tpassed when run on its own\n")
        github = FakeGitHub([(n, f"2026-12-09T0{n - 90}:00:00Z", "success",
                              [flaky("A/testB(): x"), flaky("A/testC(): x")]) for n in (98, 97)])

        status, output, markdown = self.run_main(github, "--partial")

        self.assertEqual(status, 1)
        self.assertIn("::error title=Flaky test needs a control run::A/testB() was flagged in 3 of 3 runs", output)
        self.assertNotIn("A/testC()", output)
        self.assertIn("for the tests this run of some of the ClientTests flagged", markdown)

    def test_a_partial_run_without_tests_to_count_reads_no_earlier_runs(self):
        def failing(path):
            raise AssertionError(path)
        self.upstream.write_text(f"A/testListed() | {COMMIT} | {RUN_LINK} | 2026-12-08 | flaky upstream\n")
        self.flagged.write_text("A/testListed()\tpassed when run on its own\n")
        output = io.StringIO()
        with redirect_stdout(output):
            status = subject.main([str(self.flagged), "--repo", REPO, "--branch", "main", "--run-id", "1",
                                   "--known", str(self.known), "--upstream-flaky", str(self.upstream),
                                   "--fixed", str(self.fixed), "--tests", str(self.folder), "--partial"],
                                  get=failing)

        self.assertEqual(status, 0)
        self.assertIn("none of the tests to count needed a retry", output.getvalue())

    def test_a_partial_run_fails_a_retried_totus_test(self):
        self.flagged.write_text("TotusUserAgentTests/testLearner()\tfailed, then passed on xcodebuild's retry\n")

        status, output, markdown = self.run_main(FakeGitHub([]), "--partial")

        self.assertEqual(status, 1)
        self.assertIn(f"::error title={subject.TOTUS_TITLE}::TotusUserAgentTests/testLearner()", output)
        self.assertIn(":x: `TotusUserAgentTests/testLearner()` is a Totus test", markdown)

    def test_window_holds_the_last_ten_runs(self):
        runs = [(i, f"2026-12-08T{i:02d}:00:00Z", "success", [flaky("A/testB(): x")] if i < 5 else [])
                for i in range(20, 0, -1)]
        status, output, _ = self.run_main(FakeGitHub(runs))
        self.assertEqual(status, 0)
        self.assertIn("Flagged in the last 10 runs:", output)
        self.assertNotIn("A/testB()", output)

    def test_listed_and_fixed_tests_do_not_count(self):
        self.known.write_text(f"A/testB() | {COMMIT} | {RUN_LINK} | 2026-12-08 | known\n")
        self.fixed.write_text(f"E/testF() | {COMMIT} | fixed the wait\n")
        annotations = [flaky("A/testB(): x"), flaky("E/testF(): x")]
        github = FakeGitHub([(n, f"2026-12-08T{n:02d}:00:00Z", "success", annotations) for n in (12, 11, 10)]
                            + [(9, "2026-12-09T09:00:00Z", "success", [flaky("E/testF(): after the fix")])],
                            fixes={COMMIT: "2026-12-09T00:00:00Z"})
        github.responses[next(iter(github.responses))]["workflow_runs"].sort(key=lambda r: r["created_at"],
                                                                             reverse=True)

        status, _, markdown = self.run_main(github)

        self.assertEqual(status, 0)
        self.assertIn("| `E/testF()` | 1 |", markdown)
        self.assertNotIn("A/testB()", markdown)

    def test_unreadable_history_only_warns(self):
        def failing(path):
            raise KeyError(path)
        output = io.StringIO()
        with redirect_stdout(output):
            status = subject.main([str(self.flagged), "--repo", REPO, "--branch", "main", "--run-id", "1",
                                   "--known", str(self.known), "--upstream-flaky", str(self.upstream),
                                   "--fixed", str(self.fixed)], get=failing)
        self.assertEqual(status, 0)
        self.assertIn("Could not read earlier runs", output.getvalue())

    def test_a_totus_test_fails_on_its_first_retry(self):
        (self.folder / "BaseCoordinatorTests.swift").write_text(
            "final class BaseCoordinatorTests: XCTestCase {\n"
            "    #if TOTUS\n    func testRefusesAccountRoutes() {}\n    #endif\n"
            "    func testAddChild() {}\n}\n")
        self.flagged.write_text("TotusUserAgentTests/testLearner()\tfailed, then passed on xcodebuild's retry\n"
                                "BaseCoordinatorTests/testRefusesAccountRoutes()\tpassed when run on its own\n"
                                "BaseCoordinatorTests/testAddChild()\tpassed when run on its own\n")

        status, output, markdown = self.run_main(FakeGitHub([]))

        self.assertEqual(status, 1)
        self.assertIn(f"::error title={subject.TOTUS_TITLE}::TotusUserAgentTests/testLearner(): failed", output)
        self.assertIn(f"::error title={subject.TOTUS_TITLE}::BaseCoordinatorTests/testRefusesAccountRoutes()", output)
        self.assertIn("::warning title=Flaky test::BaseCoordinatorTests/testAddChild()", output)
        self.assertNotIn("::warning title=Flaky test::TotusUserAgentTests", output)
        self.assertIn(":x: `TotusUserAgentTests/testLearner()` is a Totus test", markdown)
        self.assertNotIn("| `TotusUserAgentTests/testLearner()` | 1 |", markdown)

    def test_a_totus_test_fails_even_without_history(self):
        def failing(path):
            raise KeyError(path)
        self.flagged.write_text("TotusTrafficScenarioTests/test1Browse()\tfailed, then passed on retry\n")
        output = io.StringIO()
        with redirect_stdout(output):
            status = subject.main([str(self.flagged), "--repo", REPO, "--branch", "main", "--run-id", "1",
                                   "--known", str(self.known), "--upstream-flaky", str(self.upstream),
                                   "--fixed", str(self.fixed), "--tests", str(self.folder)], get=failing)
        self.assertEqual(status, 1)

    def test_totus_tests_in_reads_the_totus_branches(self):
        text = (
            "final class A: XCTestCase {\n"
            "    func testUpstream() {}\n"
            "    #if TOTUS\n    func testTotus() {}\n    #else\n    func testUpstreamOnly() {}\n    #endif\n"
            "    #if !TOTUS\n    func testSkipped() {}\n    #else\n    func testTotusElse() {}\n    #endif\n"
            "    #if MOZ_CHANNEL_beta\n    func testBeta() {}\n    #endif\n"
            "}\n"
            "#if TOTUS\nfinal class B: XCTestCase {\n    func testWhole() {}\n}\n#endif\n"
        )
        self.assertEqual(subject.totus_tests_in(text), {"A/testTotus()", "A/testTotusElse()", "B/testWhole()"})

    def test_annotated_test(self):
        self.assertEqual(subject.annotated_test("A/testB(): x"), "A/testB()")
        self.assertEqual(subject.annotated_test("A/testB failed in the full run"), "A/testB()")
        self.assertIsNone(subject.annotated_test("Could not read"))


if __name__ == "__main__":
    unittest.main()
