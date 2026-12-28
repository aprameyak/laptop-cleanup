import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "laptop-cleanup" / "scripts" / "cleanup.py"
OLD = time.time() - 400 * 86400


def age(path):
    os.utime(path, (OLD, OLD))


class ReadmeTest(unittest.TestCase):
    def test_platform_launchers_and_assistant_guide(self):
        root = Path(__file__).resolve().parent.parent
        readme = (root / "README.md").read_text(encoding="utf-8")
        self.assertIn("`python3` on macOS, Linux, and other Unix systems", readme)
        self.assertIn("on Windows use `python` or the `py` launcher", readme)
        self.assertIn("[SKILL.md](laptop-cleanup/SKILL.md)", readme)
        self.assertTrue((root / "laptop-cleanup" / "SKILL.md").is_file())


class CleanupTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.home = os.path.join(self.tmp, "home")
        os.makedirs(self.home)
        self.env = dict(os.environ)
        for k in ("XDG_CACHE_HOME",):
            self.env.pop(k, None)
        self.env.update({
            "HOME": self.home, "USERPROFILE": self.home,
            "LOCALAPPDATA": os.path.join(self.home, "AppData", "Local"),
            "MIN_ARTIFACT_KB": "0", "MIN_AGED_KB": "0",
        })
        self.build()

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def p(self, *parts):
        return os.path.join(self.home, *parts)

    def write(self, rel, text="x", old=False):
        path = self.p(*rel.split("/"))
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)
        if old:
            age(path)
        return path

    def build(self):
        self.write(".cache/app/blob", "data" * 100)
        self.write(".cache/id_rsa", "secret")
        self.write("Documents/thesis.txt", "keep")
        self.write("Downloads/installer.dmg", "x", old=True)
        self.write("Downloads/report.pdf", "x", old=True)
        for proj in ("web", "live"):
            self.write("code/%s/package.json" % proj, "{}", old=(proj == "web"))
            self.write("code/%s/package-lock.json" % proj, "{}", old=(proj == "web"))
            self.write("code/%s/node_modules/x/index.js" % proj, "x", old=True)
        for rel in ("code/web/node_modules/x", "code/web/node_modules", "code/live/node_modules/x", "code/live/node_modules"):
            age(self.p(*rel.split("/")))
        age(self.p("code", "web"))
        self.symlink = False
        try:
            os.symlink(self.p("Documents"), self.p(".cache", "link-to-docs"))
            self.symlink = True
        except (OSError, NotImplementedError):
            pass

    def run_cli(self, *args):
        r = subprocess.run([sys.executable, str(SCRIPT)] + list(args), env=self.env, capture_output=True, text=True, stdin=subprocess.DEVNULL)
        return r

    def scan(self):
        r = self.run_cli("scan", "--json")
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)

    def find(self, data, suffix):
        for f in data["findings"]:
            if f["path"].replace("\\", "/").endswith(suffix):
                return f
        return None

    def test_scan_lists_findings_and_deletes_nothing(self):
        data = self.scan()
        self.assertIsNotNone(self.find(data, "home/.cache"))
        self.assertIsNotNone(self.find(data, "Downloads/installer.dmg"))
        self.assertIsNotNone(self.find(data, "web/node_modules"))
        self.assertTrue(os.path.exists(self.p(".cache", "app", "blob")))

    def test_xdg_cache_home_scanning(self):
        custom = self.p("custom cache")
        blob = self.write("custom cache/app/blob", "cached" * 100)
        self.env["XDG_CACHE_HOME"] = custom
        data = self.scan()
        selected = [item for item in data["findings"] if item["label"] == "User cache"]
        self.assertEqual(len(selected), 1)
        self.assertEqual(selected[0]["kind"], "cache")
        self.assertEqual(os.path.realpath(selected[0]["path"]), os.path.realpath(custom))
        self.assertIsNone(self.find(data, "home/.cache"))
        self.assertTrue(os.path.isfile(blob))
        self.assertTrue(os.path.isfile(self.p(".cache", "app", "blob")))

        # An empty value restores the platform-independent default.
        self.env["XDG_CACHE_HOME"] = ""
        fallback = self.scan()
        self.assertIsNotNone(self.find(fallback, "home/.cache"))
        self.assertIsNone(self.find(fallback, "home/custom cache"))

    def test_skip_directories_are_not_scanned_for_project_artifacts(self):
        directory_names = (
            "Library", "Applications", "AppData", "snap", "$RECYCLE.BIN",
            "System Volume Information", "Program Files", "Program Files (x86)", "ProgramData", "lost+found",
            "System32", "Windows",
        )
        for dirname in (*directory_names, "projects"):
            project = dirname + "/example"
            self.write(project + "/package.json", "{}", old=True)
            self.write(project + "/package-lock.json", "{}", old=True)
            self.write(project + "/node_modules/x/index.js", "x", old=True)
            age(self.p(dirname, "example", "node_modules"))
            age(self.p(dirname, "example"))
        data = self.scan()
        self.assertIsNotNone(self.find(data, "projects/example/node_modules"))
        for dirname in directory_names:
            with self.subTest(dirname=dirname):
                self.assertIsNone(self.find(data, dirname + "/example/node_modules"))
                self.assertTrue(os.path.isfile(self.p(dirname, "example", "node_modules", "x", "index.js")))

    def test_risks_are_flagged(self):
        data = self.scan()
        self.assertTrue(self.find(data, "Downloads/report.pdf")["risky"])
        self.assertTrue(self.find(data, "live/node_modules")["risky"])
        self.assertFalse(self.find(data, "web/node_modules")["risky"])
        self.assertFalse(self.find(data, "home/.cache")["risky"])

    def test_documents_never_listed(self):
        data = self.scan()
        # The temporary home itself may be nested under a real Documents directory.
        for item in data["findings"]:
            relative = Path(os.path.relpath(item["path"], self.home))
            self.assertNotIn("Documents", relative.parts)

    def test_delete_selected_ids_only(self):
        data = self.scan()
        cache = self.find(data, "home/.cache")
        r = self.run_cli("delete", "--ids", str(cache["id"]))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(self.p(".cache", "app", "blob")))
        self.assertTrue(os.path.exists(self.p("Downloads", "installer.dmg")))
        self.assertTrue(os.path.exists(self.p("code", "web", "node_modules")))
        self.assertTrue(os.path.exists(self.p("Documents", "thesis.txt")))

    def test_credential_file_in_cache_is_kept(self):
        data = self.scan()
        self.run_cli("delete", "--ids", str(self.find(data, "home/.cache")["id"]))
        self.assertTrue(os.path.exists(self.p(".cache", "id_rsa")))

    def test_symlink_is_not_followed(self):
        if not self.symlink:
            self.skipTest("symlinks unavailable")
        data = self.scan()
        self.run_cli("delete", "--ids", str(self.find(data, "home/.cache")["id"]))
        self.assertFalse(os.path.lexists(self.p(".cache", "link-to-docs")))
        self.assertTrue(os.path.exists(self.p("Documents", "thesis.txt")))

    def test_all_safe_skips_risky_items(self):
        self.scan()
        r = self.run_cli("delete", "--all-safe")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(self.p("code", "web", "node_modules")))
        self.assertTrue(os.path.exists(self.p("code", "live", "node_modules")))
        self.assertTrue(os.path.exists(self.p("Downloads", "report.pdf")))

    def test_risky_item_needs_allow_risky(self):
        data = self.scan()
        item = self.find(data, "Downloads/report.pdf")
        r = self.run_cli("delete", "--ids", str(item["id"]))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.exists(self.p("Downloads", "report.pdf")))
        self.assertIn("allow-risky", r.stdout)

    def test_risky_item_deleted_with_allow_risky(self):
        data = self.scan()
        item = self.find(data, "Downloads/report.pdf")
        self.run_cli("delete", "--ids", str(item["id"]), "--allow-risky")
        self.assertFalse(os.path.exists(self.p("Downloads", "report.pdf")))

    def test_item_changed_after_scan_is_skipped(self):
        data = self.scan()
        item = self.find(data, "Downloads/installer.dmg")
        os.utime(self.p("Downloads", "installer.dmg"), (time.time(), time.time()))
        r = self.run_cli("delete", "--ids", str(item["id"]), "--allow-risky")
        self.assertTrue(os.path.exists(self.p("Downloads", "installer.dmg")))
        self.assertIn("changed since the scan", r.stdout)

    def test_huge_id_range_is_handled(self):
        self.scan()
        r = self.run_cli("delete", "--ids", "1-999999999999")
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_damaged_scan_file_is_rejected(self):
        self.scan()
        with open(self.p(".laptop-cleanup", "last-scan.json"), "w") as f:
            f.write('{"time": 1}')
        r = self.run_cli("delete", "--ids", "1")
        self.assertNotEqual(r.returncode, 0)
        self.assertTrue(os.path.exists(self.p(".cache", "app", "blob")))

    def test_tampered_scan_cannot_reach_protected_paths(self):
        data = self.scan()
        snap = self.p(".laptop-cleanup", "last-scan.json")
        with open(snap) as f:
            blob = json.load(f)
        blob["findings"][0].update({"path": self.p("Documents", "thesis.txt"), "mode": "self", "kind": "cache", "risks": [], "mtime": os.lstat(self.p("Documents", "thesis.txt")).st_mtime})
        with open(snap, "w") as f:
            json.dump(blob, f)
        r = self.run_cli("delete", "--ids", str(blob["findings"][0]["id"]))
        self.assertTrue(os.path.exists(self.p("Documents", "thesis.txt")))
        self.assertIn("protected", r.stdout)

    def test_default_exclude_file_is_honored(self):
        with open(self.p(".laptop-cleanup", "exclude.txt") if os.path.isdir(self.p(".laptop-cleanup")) else self._mk_state(), "w") as f:
            f.write(self.p(".cache") + "\n")
        data = self.scan()
        self.assertIsNone(self.find(data, "home/.cache"))

    def _mk_state(self):
        os.makedirs(self.p(".laptop-cleanup"))
        return self.p(".laptop-cleanup", "exclude.txt")

    def test_dry_run_deletes_nothing(self):
        self.scan()
        r = self.run_cli("delete", "--all-safe", "--dry-run")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(os.path.exists(self.p(".cache", "app", "blob")))
        self.assertTrue(os.path.exists(self.p("code", "web", "node_modules")))

    def test_delete_requires_a_scan(self):
        r = self.run_cli("delete", "--ids", "1")
        self.assertNotEqual(r.returncode, 0)

    def test_delete_requires_selection(self):
        self.scan()
        r = self.run_cli("delete")
        self.assertEqual(r.returncode, 2)

    def test_unknown_ids_delete_nothing(self):
        self.scan()
        r = self.run_cli("delete", "--ids", "999")
        self.assertNotEqual(r.returncode, 0)
        self.assertTrue(os.path.exists(self.p(".cache", "app", "blob")))

    def test_exclude_file_hides_and_protects(self):
        ex = os.path.join(self.tmp, "ex.txt")
        with open(ex, "w") as f:
            f.write(self.p(".cache") + "\n")
        r = self.run_cli("scan", "--json", "--exclude-file", ex)
        data = json.loads(r.stdout)
        self.assertIsNone(self.find(data, "home/.cache"))

    def test_audit_log_written(self):
        data = self.scan()
        self.run_cli("delete", "--ids", str(self.find(data, "home/.cache")["id"]))
        log = self.p(".laptop-cleanup", "log.tsv")
        self.assertTrue(os.path.getsize(log) > 0)

    def test_lock_released_and_stale_lock_recovered(self):
        data = self.scan()
        lock = self.p(".laptop-cleanup", "lock")
        os.makedirs(lock)
        with open(os.path.join(lock, "pid"), "w") as f:
            f.write("999999")
        if sys.platform == "win32":
            age(lock)
            os.utime(lock, (OLD, OLD))
        r = self.run_cli("delete", "--ids", str(self.find(data, "home/.cache")["id"]))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(os.path.exists(lock))

    def test_bad_input_exits_2(self):
        self.assertEqual(self.run_cli("--bogus").returncode, 2)
        self.assertEqual(self.run_cli("scan", "--stale-days", "x").returncode, 2)

    def test_non_interactive_default_only_lists(self):
        r = self.run_cli()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("Nothing is deleted until you choose", r.stdout)
        self.assertTrue(os.path.exists(self.p(".cache", "app", "blob")))


if __name__ == "__main__":
    unittest.main()
