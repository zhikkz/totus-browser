# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ci"))

import tab_requests as subject  # noqa: E402


def page(path, accept, cookies):
    return f"1765450000.000 PAGE requests.totus.test{path} accept={accept} cookies={cookies}"


GOOD = [
    "1765450000.000 SOCKS CONNECT requests.totus.test:80 (name)",
    page("/", "text/html", "-"),
    page("/image.png", "image/webp", "totus-page-1"),
    page("/", "*/*", "-"),
    page("/favicon.ico", "*/*", "-"),
    page("/image.png", "*/*", "totus-page-1"),
    page("/image.png", "*/*", "totus-image-2,totus-page-1"),
    page("/download.bin", "text/html", "totus-image-2,totus-image-3,totus-page-1"),
    page("/download.bin", "*/*", "totus-download-1,totus-image-2,totus-image-3,totus-page-1"),
    page("/pass.pkpass", "text/html", "totus-download-2,totus-page-1"),
    page("/pass.pkpass", "*/*", "totus-download-2,totus-pass-1,totus-page-1"),
    page("/?source", "*/*", "totus-download-1,totus-download-2,totus-image-3,totus-pass-2,totus-page-1"),
]


class TabRequestsTests(unittest.TestCase):
    def test_requests_are_numbered_by_file_and_split_by_who_asked(self):
        found = subject.requests(GOOD)
        self.assertEqual([(r.path, r.number, r.by_app) for r in found if r.path == "/"],
                         [("/", 1, False), ("/", 2, True), ("/", 3, True)])
        self.assertEqual(found[-1].cookies, {"totus-download-1", "totus-download-2", "totus-image-3", "totus-pass-2",
                                             "totus-page-1"})

    def test_a_scenario_that_went_through_the_proxy_and_kept_the_cookies_passes(self):
        self.assertEqual(subject.problems(subject.requests(GOOD)), [])

    def test_the_apps_download_counts_even_with_the_web_views_accept_header(self):
        lines = [line.replace("/download.bin accept=*/*", "/download.bin accept=text/html") for line in GOOD]
        self.assertEqual(subject.problems(subject.requests(lines)), [])

    def test_a_request_that_never_reached_the_proxy_fails(self):
        lines = [line for line in GOOD if "/download.bin accept=*/*" not in line]
        problems = subject.problems(subject.requests(lines))
        self.assertIn("the app asked for /download.bin 0 times, not 1", problems[0])

    def test_a_copy_of_the_image_that_never_reached_the_proxy_fails(self):
        lines = [line for line in GOOD if "/image.png accept=*/* cookies=totus-image-2" not in line]
        problems = subject.problems(subject.requests(lines))
        self.assertIn("the app asked for /image.png 1 times, not 2", problems[0])

    def test_a_request_without_the_tabs_cookies_fails(self):
        lines = [line.replace("totus-pass-1,totus-page-1", "totus-pass-1") for line in GOOD]
        self.assertEqual(subject.problems(subject.requests(lines)),
                         ["1 of the app's requests for /pass.pkpass did not carry the tab's cookie totus-page-1"])

    def test_the_site_icon_fetcher_reading_the_page_without_cookies_is_fine(self):
        lines = GOOD + [page("/", "*/*", "-"), page("/", "text/html", "totus-page-1")]
        self.assertEqual(subject.problems(subject.requests(lines)), [])

    def test_cookies_set_only_on_the_web_views_requests_do_not_count_as_written_back(self):
        lines = GOOD[:-1] + [page("/?source", "*/*", "totus-download-1,totus-image-3,totus-pass-2,totus-page-1")]
        problems = subject.problems(subject.requests(lines))
        self.assertEqual(len(problems), 1, problems)
        self.assertIn("set on the app's request for /download.bin", problems[0])

    def test_main_reports_and_fails(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        log = Path(directory.name) / "proxy.log"
        log.write_text("\n".join(GOOD[:3]) + "\n", encoding="utf-8")
        self.assertEqual(subject.main([str(log)]), 1)
        log.write_text("\n".join(GOOD) + "\n", encoding="utf-8")
        self.assertEqual(subject.main([str(log)]), 0)


if __name__ == "__main__":
    unittest.main()
