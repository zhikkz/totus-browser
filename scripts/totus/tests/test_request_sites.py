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

import request_sites as subject  # noqa: E402


class RequestApiTests(unittest.TestCase):
    def test_finds_the_ways_to_send_a_request(self):
        samples = {
            "let session = URLSession(configuration: .default)": "URLSession(",
            "URLSession.shared.dataTask(with: url)": ".dataTask(",
            "let (data, _) = try await session.data(\n    for: request)": ".data( for:",
            "try await session.download(from: url)": ".download(from:",
            "session.uploadTaskWith(with: request, from: body)": ".uploadTaskWith(",
            "let provider = LPMetadataProvider()": "LPMetadataProvider(",
            "final class Downloader: ImageDownloader {}": "ImageDownloader",
            "Viaduct.shared.initialize(userAgent: ua)": "Viaduct.shared",
            "let text = try String(contentsOf: url)": "String(contentsOf:",
        }
        for line, api in samples.items():
            self.assertIn(api, subject.request_apis(line), line)

    def test_ignores_types_and_comments(self):
        text = (
            "func f() -> URLSession.AuthChallengeDisposition { .performDefaultHandling }\n"
            "// URLSession.shared.dataTask(with: url)\n"
            "/* let provider = LPMetadataProvider() */\n"
            "let config = URLSessionConfiguration.default\n"
        )
        self.assertEqual(subject.request_apis(text), [])

    def test_scan_skips_tests(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "App").mkdir()
            (root / "AppTests").mkdir()
            (root / "App" / "Client.swift").write_text("URLSession.shared.dataTask(with: url)")
            (root / "AppTests" / "ClientTests.swift").write_text("URLSession.shared.dataTask(with: url)")
            (root / "App" / "Model.swift").write_text("struct Model {}")

            found = subject.scan(sources=(root,), root=root)

        self.assertEqual(list(found), ["App/Client.swift"])


class ListTests(unittest.TestCase):
    def test_parses_kinds_and_via_targets(self):
        entries, problems = subject.parse_list(
            "# comment\n"
            "A.swift | gated | suggestions\n"
            "B.swift | via A.swift, C.swift | hero images\n"
            "D.swift | off | breach alerts\n"
        )
        self.assertEqual(problems, [])
        self.assertEqual(entries["A.swift"], ("gated", [], "suggestions"))
        self.assertEqual(entries["B.swift"], ("via", ["A.swift", "C.swift"], "hero images"))

    def test_reports_malformed_lines(self):
        _, problems = subject.parse_list("A.swift | gated\nB.swift | sometimes | note\nC.swift | via | note\n")
        self.assertEqual(len(problems), 3, problems)

    def test_reports_duplicates(self):
        _, problems = subject.parse_list("A.swift | off | x\nA.swift | local | y\n")
        self.assertIn("listed twice", problems[0])


class ProblemTests(unittest.TestCase):
    FILES = {
        "Gated.swift": "let route = TotusProfileRoutes.shared.configure(configuration, forProfile: id)\n"
                       "TotusNetwork.shared.prepare(request, route: route)\nsession.dataTask(with: request)",
        "Slot.swift": "let (session, route) = sessionSlot.session()\nlet slot: TotusSessionSlot\n"
                      "session.totusDataTask(with: request, route: route) { _, _, _ in }",
        "Injected.swift": "init(routes: TotusProfileRoutes = .shared) {}\n"
                          "let route = routes.configure(configuration, forProfile: id)\n"
                          "TotusNetwork.shared.prepare(request, route: route)\nURLSession(configuration: configuration)",
        "Unused.swift": "init(routes: TotusProfileRoutes = .shared) {}\n"
                        "TotusNetwork.shared.prepare(request, route: route)\nURLSession.shared.dataTask(with: request)",
        "Direct.swift": "TotusNetwork.shared.prepare(request, route: route)\nURLSession.shared.dataTask(with: request)",
        "Ungated.swift": "URLSession.shared.dataTask(with: url)",
        "Quiet.swift": "struct Quiet {}",
    }

    def check(self, found, listing):
        entries, problems = subject.parse_list(listing)
        self.assertEqual(problems, [])
        return subject.problems(found, entries, self.FILES.get)

    def test_a_new_request_site_must_be_listed(self):
        problems = self.check({"Ungated.swift": [".dataTask("]}, "")
        self.assertIn("not in request-sites.txt", problems[0])

    def test_a_gated_file_must_use_totus_network(self):
        found = {"Gated.swift": [".dataTask("], "Ungated.swift": [".dataTask("]}
        problems = self.check(found, "Gated.swift | gated | a\nUngated.swift | gated | b\n")
        self.assertEqual(problems[0], "Ungated.swift is listed as gated but does not send through TotusNetwork")

    def test_a_gated_file_must_use_the_profile_session(self):
        names = ("Gated.swift", "Slot.swift", "Injected.swift", "Unused.swift", "Direct.swift")
        found = {name: [".dataTask("] for name in names}
        problems = self.check(found, "".join(f"{name} | gated | n\n" for name in names))
        self.assertEqual(len(problems), 2, problems)
        self.assertIn("Unused.swift is listed as gated but does not take its session from TotusProfileRoutes", problems[0])
        self.assertIn("Direct.swift is listed as gated but does not take its session from TotusProfileRoutes", problems[1])

    def test_via_targets_must_be_gated(self):
        found = {"Gated.swift": [".dataTask("], "Ungated.swift": [".dataTask("], "Hero.swift": ["LPMetadataProvider("]}
        problems = self.check(found, "Gated.swift | gated | a\nUngated.swift | off | b\n"
                                     "Hero.swift | via Gated.swift, Ungated.swift | c\n")
        self.assertEqual(problems, ["Hero.swift sends via Ungated.swift, which is not listed as gated"])

    def test_stale_entries_are_reported(self):
        problems = self.check({}, "Quiet.swift | local | x\nGone.swift | off | y\n")
        self.assertEqual(problems, [
            "Quiet.swift is in request-sites.txt but no longer uses a request API; remove it",
            "Gone.swift is in request-sites.txt but does not exist; remove it",
        ])


class RepositoryTests(unittest.TestCase):
    def test_the_repository_passes(self):
        output = io.StringIO()
        with redirect_stdout(output):
            status = subject.main([])
        self.assertEqual(status, 0, output.getvalue())


if __name__ == "__main__":
    unittest.main()
