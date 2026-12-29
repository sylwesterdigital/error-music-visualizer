"""Offline archive and local Git tests; never contact GitHub or Apple."""
import contextlib
import io
import json
import os
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[2]
WATCHER = PROJECT / "watch-updates.sh"
PACKAGE = PROJECT / "app/scripts/package-update.py"

def load_watcher(root):
    source = WATCHER.read_text().split("<<'ERROR_WATCHER_PY'\n", 1)[1].split("\nERROR_WATCHER_PY\n", 1)[0]
    namespace = {"__name__": "watcher_offline_test"}
    argv, mask = sys.argv, os.umask(0o077)
    try:
        sys.argv = [str(WATCHER), str(root)]
        exec(compile(source, str(WATCHER), "exec"), namespace)
    finally:
        sys.argv = argv
        os.umask(mask)
    return namespace

class ReleaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.fixture_dir = tempfile.TemporaryDirectory()
        output = Path(cls.fixture_dir.name)
        subprocess.run([sys.executable, str(PACKAGE), "--output", str(output)], check=True, stdout=subprocess.DEVNULL)
        cls.original = next(output.glob("*.zip"))
    @classmethod
    def tearDownClass(cls):
        cls.fixture_dir.cleanup()
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.w = load_watcher(self.root)
    def tearDown(self):
        self.tmp.cleanup()
    def modified(self, change):
        target = self.root / self.original.name
        with zipfile.ZipFile(self.original) as original, zipfile.ZipFile(target, "w") as new:
            for info in original.infolist():
                name, data = info, original.read(info)
                replacement = change(info.filename, data)
                if replacement is not None:
                    new.writestr(name, replacement)
        return target
    def expect_bad(self, file):
        with self.assertRaises(self.w["Failure"]):
            self.w["validate_zip"](file)
    def test_valid_extract(self):
        source = self.root / "staged"
        m = self.w["validate_zip"](self.original,source)
        self.assertEqual(m["product"], "Error")
        self.assertTrue(os.access(source/"watch-updates.sh",os.X_OK))
        self.assertEqual((source/"watch-updates.sh").read_bytes(),WATCHER.read_bytes())
    def test_tampered_source(self):
        self.expect_bad(self.modified(lambda n,d:d+b"\n" if n=="app/Error/Sources/main.swift" else d))
    def test_version_mismatch(self):
        def modify(n,d):
            if n!="manifest.json":return d
            m=json.loads(d);m["version"]="99.99.99";return json.dumps(m).encode()
        self.expect_bad(self.modified(modify))
    def test_traversal(self):
        p=self.modified(lambda n,d:d)
        with zipfile.ZipFile(p,"a") as z:z.writestr("app/../../outside","bad")
        self.expect_bad(p)
    def test_symlink(self):
        p=self.modified(lambda n,d:d)
        with zipfile.ZipFile(p,"a") as z:
            i=zipfile.ZipInfo("app/evil")
            i.create_system=3;i.external_attr=(stat.S_IFLNK|0o777)<<16
            z.writestr(i,"/etc/passwd")
        self.expect_bad(p)
    def test_case_collision(self):
        p=self.modified(lambda n,d:d)
        with zipfile.ZipFile(p,"a") as z:z.writestr("APP/Error/Info.plist","bad")
        self.expect_bad(p)
    def test_manifest_missing_source(self):
        self.expect_bad(self.modified(lambda n,d:None if n=="app/Error/Sources/main.swift" else d))
    def test_bootstrap_git_install(self):
        run=self.w["git"]
        run("init","-b","main")
        run("config","user.name","Offline Release Test")
        run("config","user.email","test@example.invalid")
        run("remote","add","origin",self.w["REMOTE"])
        (self.root/"README.md").write_text("# error-music-visualizer\n")
        run("add","README.md");run("commit","-m","Initial repository")
        base=self.w["head"]()
        self.w["init_local"]()
        (self.root/"updates"/self.original.name).write_bytes(self.original.read_bytes())
        staged=self.root/".error-release"/"staged"
        m=self.w["validate_zip"](self.original,staged)
        shutil.copy2(WATCHER,self.root/"watch-updates.sh")
        self.w["check_clean"](base,staged,m)
        self.w["check_ownership"](staged,m,None)
        (self.root/"unrelated.txt").write_text("local unsaved work")
        with self.assertRaises(self.w["Failure"]):self.w["check_clean"](base,staged,m)
        (self.root/"unrelated.txt").unlink()
        self.w["install_source"](staged,m,None)
        run("commit","-m","Offline release")
        self.assertEqual(self.w["installed_manifest"](self.w["head"]()),m)
        self.assertEqual(self.w["dirty_paths"](),[])
        tracked=run("ls-files").stdout.splitlines()
        self.assertTrue("watch-updates.sh" in tracked)
        self.assertFalse(any(p.startswith(("updates/","dist/",".error-release/")) for p in tracked))
if __name__=="__main__":unittest.main()
