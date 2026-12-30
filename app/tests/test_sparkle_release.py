"""Offline trust configuration, feed/asset validation and watcher migration tests."""
import base64
import importlib.util
import json
import plistlib
import tempfile
from unittest.mock import patch
import unittest
from pathlib import Path
from types import SimpleNamespace
from xml.sax.saxutils import escape
from test_watcher import load_watcher

ROOT=Path(__file__).resolve().parents[2]
HELPER=ROOT/"app/scripts/sparkle-release.py"
spec=importlib.util.spec_from_file_location("sparkle_release",HELPER)
sp=importlib.util.module_from_spec(spec)
spec.loader.exec_module(sp)
KEY=base64.b64encode(bytes(range(32))).decode()
SIG=base64.b64encode(bytes(range(64))).decode()
VERSION="0.1.3"
BUILD=4

class SparkleDistributionTests(unittest.TestCase):
    """Regression fixtures model the Sparkle tar.xz extracted on the Mac."""
    def setUp(self):
        self.t=tempfile.TemporaryDirectory()
        self.dist=Path(self.t.name)/"Sparkle distribution"
        self.dist.mkdir()
        self.lipo_calls=[]
        self.mock=patch.object(sp,"call",side_effect=self.lipo)
        self.mock.start()
    def tearDown(self):
        self.mock.stop()
        self.t.cleanup()
    def lipo(self,*args,**kw):
        # Validate the real lipo argument order; simulate Mach-O slices.
        self.assertEqual(args[:2],("xcrun","lipo"))
        self.assertEqual(args[3:],("-verify_arch","arm64","x86_64"))
        self.assertFalse(kw["check"])
        self.lipo_calls.append(args[2])
        return SimpleNamespace(returncode=0 if args[2].read_bytes()==b"universal" else 1)
    def write(self,path,contents=b"test",executable=True):
        path.parent.mkdir(parents=True,exist_ok=True)
        path.write_bytes(contents)
        path.chmod(0o755 if executable else 0o644)
    def framework(self,rel,arch=b"universal"):
        p=self.dist/rel
        self.write(p/"Versions/B/Sparkle",arch)
        self.write(p/"Versions/B/Autoupdate")
        self.write(p/"Versions/B/Updater.app/Contents/MacOS/Updater")
        self.write(p/"Versions/B/Modules/module.modulemap",executable=False)
        (p/"Modules").symlink_to("Versions/B/Modules")
        return p
    def tools(self,rel,complete=True):
        p=self.dist/rel
        for name in ("generate_keys","generate_appcast","sign_update") if complete else ("generate_keys",):
            self.write(p/name)
        return p
    def test_multiple_frameworks_and_dsym_tool(self):
        plain=self.framework("Sparkle.framework")
        self.framework("Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework")
        official=self.tools("bin")
        self.tools("bin/generate_keys.dSYM/Contents/Resources/DWARF",complete=False)
        f,t=sp.discover_distribution(self.dist)
        self.assertEqual((f,t),(plain,official))
        self.assertEqual(len(self.lipo_calls),1)
    def test_xcframework_only_with_wrapper(self):
        actual=self.framework("wrapped/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework")
        official=self.tools("wrapped/bin")
        self.assertEqual(sp.discover_distribution(self.dist),(actual,official))
    def test_incomplete_and_wrong_arch_fallback(self):
        plain=self.framework("Sparkle.framework",b"arm64-only")
        actual=self.framework("Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework")
        self.tools("bin",complete=False)
        official=self.tools("wrapped/bin")
        self.assertEqual(sp.discover_distribution(self.dist),(actual,official))
        self.assertEqual(self.lipo_calls,[plain/"Versions/B/Sparkle",actual/"Versions/B/Sparkle"])
    def test_symlink_alias_resolved(self):
        actual=self.framework("Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework")
        (self.dist/"Sparkle.framework").symlink_to(actual,target_is_directory=True)
        official=self.tools("bin")
        self.assertEqual(sp.discover_distribution(self.dist),(actual,official))
    def test_missing_helper_or_arch_gets_diagnostic(self):
        framework=self.framework("Sparkle.framework")
        (framework/"Versions/B/Autoupdate").unlink()
        self.tools("bin",complete=False)
        with self.assertRaisesRegex(RuntimeError,r"Framework candidates: Sparkle.framework.*Tool directories: bin.*missing executable"):
            sp.discover_distribution(self.dist)
    def test_no_mixed_tool_directories(self):
        self.framework("Sparkle.framework")
        self.tools("bin",complete=False)
        self.write(self.dist/"other/bin/generate_appcast")
        self.write(self.dist/"other/bin/sign_update")
        with self.assertRaisesRegex(RuntimeError,"Unable to select a complete Sparkle distribution"):
            sp.discover_distribution(self.dist)

class SparkleTests(unittest.TestCase):
    def setUp(self):
        self.t=tempfile.TemporaryDirectory()
        self.root=Path(self.t.name)
        self.name=f"Error-{VERSION}-update.zip"
        self.archive=self.root/self.name
        self.archive.write_bytes(b"offline archive fixture")
        self.delta="Error4-3.delta"
        self.prefix=f"https://github.com/{sp.REPO}/releases/download/v{VERSION}/"
        self.feed=self.root/"appcast.xml"
        self.args=SimpleNamespace(output=self.root,version=VERSION,build=BUILD)
        self.write_feed()
    def tearDown(self):self.t.cleanup()
    def write_feed(self,*,delta=False,version=BUILD,url=None,length=None,signature=SIG,bundle=None):
        extra=""
        if delta:
            (self.root/self.delta).write_bytes(b"delta fixture")
            extra=f'<sparkle:deltas><enclosure url="{self.prefix}{self.delta}" sparkle:edSignature="{SIG}" length="{(self.root/self.delta).stat().st_size}" sparkle:deltaFrom="3"/></sparkle:deltas>'
        self.feed.write_text(f'''<?xml version="1.0"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
<sparkle:bundleIdentifier>{bundle or sp.ACCOUNT}</sparkle:bundleIdentifier>
<item><sparkle:version>{version}</sparkle:version><sparkle:shortVersionString>{VERSION}</sparkle:shortVersionString>
<description>Test fixture</description><enclosure url="{escape(url or self.prefix+self.name)}" length="{length if length is not None else self.archive.stat().st_size}" sparkle:edSignature="{signature}"/>
{extra}</item></channel></rss>''')
    def inventory(self):
        names=sp.enclosure_assets(self.root,VERSION,BUILD)
        (self.root/"sparkle-info.json").write_text(json.dumps({"format":1,"version":VERSION,"build":BUILD,"bundle_id":sp.ACCOUNT,
           "public_key":KEY,"feed_url":sp.FEED,"assets":{n:sp.digest(self.root/n) for n in names}}))
        return names
    def test_configuration(self):
        work=self.root/"work";work.mkdir()
        (work/"public-key.txt").write_text(KEY)
        plist=self.root/"Info.plist"
        plist.write_bytes(plistlib.dumps({"CFBundleIdentifier":sp.ACCOUNT}))
        sp.configure_plist(SimpleNamespace(work=work,plist=plist))
        data=plistlib.loads(plist.read_bytes())
        self.assertEqual(data["SUPublicEDKey"],KEY)
        self.assertEqual(data["SUFeedURL"],sp.FEED)
        self.assertTrue(data["SURequireSignedFeed"])
        self.assertTrue(data["SUVerifyUpdateBeforeExtraction"])
        self.assertTrue(data["SURequireFeedBundleIdentifier"])
        self.assertFalse(data["SUAllowsAutomaticUpdates"])
    def test_archive_and_delta(self):
        self.write_feed(delta=True)
        self.assertEqual(self.inventory(),["appcast.xml",self.name,self.delta])
        sp.validate(self.args)
    def test_full_archive_only(self):
        self.assertEqual(self.inventory(),["appcast.xml",self.name])
        sp.validate(self.args)
    def test_wrong_version_or_identifier(self):
        self.write_feed(version=3)
        with self.assertRaises(RuntimeError):self.inventory()
        self.write_feed(bundle="com.other.app")
        with self.assertRaises(RuntimeError):self.inventory()
    def test_wrong_url_or_signature(self):
        self.write_feed(url="https://untrusted.invalid/"+self.name)
        with self.assertRaises(RuntimeError):self.inventory()
        self.write_feed(signature="invalid")
        with self.assertRaises(RuntimeError):self.inventory()
    def test_wrong_size(self):
        self.write_feed(length=0)
        with self.assertRaises(RuntimeError):self.inventory()
    def test_modified_asset(self):
        self.inventory()
        self.archive.write_bytes(b"forged archive fixture")
        with self.assertRaises(RuntimeError):sp.validate(self.args)
    def test_invalid_key(self):
        with self.assertRaises(RuntimeError):sp.public_key("bad")
        self.assertEqual(sp.public_key(KEY),KEY)
    def test_watcher_requires_sparkle_assets(self):
        self.inventory()
        dmg=self.root/f"Error-{VERSION}-universal.dmg";dmg.write_bytes(b"dmg fixture")
        (self.root/(dmg.name+".sha256")).write_text(f"{sp.digest(dmg)}  {dmg.name}\n")
        for n in ("notary-app.json","notary-dmg.json"):(self.root/n).write_text('{"status":"Accepted"}')
        watcher=load_watcher(self.root)
        manifest={"files":{watcher["SPARKLE_MARKER"]:"fixture"},"build":BUILD}
        assets=watcher["file_check"](self.root,VERSION,ROOT,manifest)
        self.assertEqual({p.name for p in assets},{dmg.name,dmg.name+".sha256","appcast.xml",self.name,"sparkle-info.json"})
        self.feed.unlink()
        with self.assertRaises(watcher["Failure"]):watcher["file_check"](self.root,VERSION,ROOT,manifest)
    def test_busy_guard_and_release_pipeline(self):
        src=(ROOT/"app/Error/Sources/main.swift").read_text()
        for token in ("c.exporting","c.recorder.armed","c.recorder.running","c.recorder.dirty","c.audioPlayer?.isPlaying","shouldPostponeRelaunchForUpdate"):
            self.assertIn(token,src)
        build=(ROOT/"app/scripts/build-release.sh").read_text()
        self.assertLess(build.index('xcrun stapler staple "$app"'),build.index('sparkle-release.py" finalize'))
        self.assertIn('ERROR_SPARKLE_PUBLISH',build)

if __name__=="__main__":unittest.main()
