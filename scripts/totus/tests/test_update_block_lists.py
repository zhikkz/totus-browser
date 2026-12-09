# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/

import hashlib
import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stderr, redirect_stdout
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import update_block_lists as subject  # noqa: E402

SERVER = "https://rs.example/v1"
ATTACHMENTS = "https://cdn.example/attachments/"


def rules(name):
    return json.dumps([{"trigger": {"url-filter": name}, "action": {"type": "block"}}]).encode()


class FakeServer:
    def __init__(self, lists, extra_records=()):
        self.responses = {SERVER + "/": json.dumps(
            {"capabilities": {"attachments": {"base_url": ATTACHMENTS}}}).encode()}
        records = list(extra_records)
        for name, data in lists.items():
            location = f"main/tp/{name}-file.json"
            self.responses[ATTACHMENTS + location] = data
            records.append({"id": name, "name": name, "attachment": {
                "hash": hashlib.sha256(data).hexdigest(), "size": len(data),
                "location": location, "mimetype": "application/json"}})
        self.responses[SERVER + subject.RECORDS] = json.dumps({"data": records}).encode()
        self.requests = []

    def get(self, url):
        self.requests.append(url)
        if url not in self.responses:
            raise subject.FetchError(f"{url}: 404")
        return self.responses[url]


class UpdateBlockListsTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.root = Path(self.directory.name)
        self.upstream = self.root / subject.UPSTREAM_DIR
        self.easylist = self.root / subject.EASYLIST_DIR
        self.upstream.mkdir(parents=True)
        self.easylist.mkdir(parents=True)

    def tearDown(self):
        self.directory.cleanup()

    def run_main(self, server, *args):
        out, err = io.StringIO(), io.StringIO()
        with redirect_stdout(out), redirect_stderr(err):
            status = subject.main(list(args), root=self.root, get=server.get, server=SERVER)
        return status, out.getvalue() + err.getvalue()

    def test_writes_each_list_next_to_its_licence(self):
        server = FakeServer({"disconnect-block-social": rules("social"), "ad-block": rules("ads")})

        status, output = self.run_main(server)

        self.assertEqual(status, 0, output)
        self.assertEqual((self.upstream / "disconnect-block-social.json").read_bytes(), rules("social"))
        self.assertEqual((self.easylist / "ad-block.json").read_bytes(), rules("ads"))
        self.assertFalse((self.upstream / "ad-block.json").exists())

    def test_current_lists_are_not_downloaded_again(self):
        (self.easylist / "ad-block.json").write_bytes(rules("ads"))
        server = FakeServer({"ad-block": rules("ads")})

        status, output = self.run_main(server)

        self.assertEqual(status, 0, output)
        self.assertIn("All block lists are current", output)
        self.assertNotIn(ATTACHMENTS + "main/tp/ad-block-file.json", server.requests)

    def test_check_reports_out_of_date_lists_without_writing(self):
        (self.easylist / "ad-block.json").write_bytes(rules("old"))
        server = FakeServer({"ad-block": rules("new")})

        status, output = self.run_main(server, "--check")

        self.assertEqual(status, 1)
        self.assertIn("Out of date: firefox-ios/Client/Totus/BlockLists/EasyList/ad-block.json", output)
        self.assertEqual((self.easylist / "ad-block.json").read_bytes(), rules("old"))

    def test_check_passes_when_current(self):
        (self.easylist / "ad-block.json").write_bytes(rules("ads"))
        status, output = self.run_main(FakeServer({"ad-block": rules("ads")}), "--check")
        self.assertEqual(status, 0, output)

    def test_list_without_licence_entry_is_a_problem_and_not_written(self):
        server = FakeServer({"ad-block": rules("ads"), "new-list": rules("new")})

        status, output = self.run_main(server)

        self.assertEqual(status, 1)
        self.assertIn("new-list: new list with no licence entry", output)
        self.assertEqual(list(self.root.rglob("new-list.json")), [])
        self.assertTrue((self.easylist / "ad-block.json").exists())

    def test_list_removed_from_server_is_a_problem(self):
        (self.upstream / "disconnect-block-gone.json").write_bytes(rules("gone"))

        status, output = self.run_main(FakeServer({"ad-block": rules("ads")}))

        self.assertEqual(status, 1)
        self.assertIn("disconnect-block-gone.json: no longer on the server", output)

    def test_checksum_mismatch_keeps_the_old_file(self):
        (self.easylist / "ad-block.json").write_bytes(rules("old"))
        server = FakeServer({"ad-block": rules("new")})
        server.responses[ATTACHMENTS + "main/tp/ad-block-file.json"] = rules("tampered")

        status, output = self.run_main(server)

        self.assertEqual(status, 2)
        self.assertIn("does not match the record", output)
        self.assertEqual((self.easylist / "ad-block.json").read_bytes(), rules("old"))

    def test_attachment_that_is_not_a_rule_list_is_rejected(self):
        data = b'{"rules": []}'
        server = FakeServer({"ad-block": data})

        status, output = self.run_main(server)

        self.assertEqual(status, 2)
        self.assertIn("not a content blocking list", output)
        self.assertFalse((self.easylist / "ad-block.json").exists())

    def test_network_error_exits_2(self):
        server = FakeServer({})
        del server.responses[SERVER + "/"]

        status, output = self.run_main(server, "--check")

        self.assertEqual(status, 2)
        self.assertIn("Could not check the block lists", output)

    def test_summary_lists_licences_and_status(self):
        (self.easylist / "ad-block.json").write_bytes(rules("ads"))
        server = FakeServer({"ad-block": rules("ads"), "disconnect-block-social": rules("social")})
        summary = self.root / "summary.md"

        status, output = self.run_main(server, "--check", "--summary", str(summary))

        self.assertEqual(status, 1, output)
        text = summary.read_text()
        self.assertIn("| ad-block | EasyList, GPL-3.0-or-later or CC BY-SA 3.0 or later |", text)
        self.assertIn("| disconnect-block-social | Disconnect, CC BY-NC-SA 4.0 |", text)
        self.assertIn("| current |", text)
        self.assertIn("| out of date |", text)

    def test_every_shipped_list_has_a_licence_entry_and_licence_file(self):
        root = subject.ROOT
        shipped = sorted((root / subject.UPSTREAM_DIR).glob("disconnect-block-*.json"))
        shipped.append(root / subject.EASYLIST_DIR / "ad-block.json")
        for path in shipped:
            self.assertTrue(path.exists(), path)
            self.assertIsNotNone(subject.destination(path.stem), path)
        self.assertTrue((root / subject.UPSTREAM_DIR / "LICENSE.md").exists())
        self.assertTrue((root / subject.EASYLIST_DIR / "EasyList-LICENSE.md").exists())
        self.assertEqual(sorted(p.name for p in (root / subject.EASYLIST_DIR).iterdir()),
                         ["EasyList-LICENSE.md", "ad-block.json"])


if __name__ == "__main__":
    unittest.main()
