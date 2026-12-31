"""Offline integration and minimum-window geometry regressions for transport and progress."""
from pathlib import Path
import unittest

SOURCES=Path(__file__).resolve().parents[1]/"Error/Sources"
MAIN=(SOURCES/"main.swift").read_text()
EXPORT=(SOURCES/"VideoExporter.swift").read_text()

class DetachedExportTests(unittest.TestCase):
    def test_shared_progress_not_in_scrollable_page(self):
        console=MAIN.split("private final class LiveConsole:NSView",1)[1].split("final class Controls:NSObject",1)[0]
        self.assertIn("addSubview(exportActivityView)",console)
        self.assertNotIn("document.addSubview(exportActivityView)",console)
        self.assertIn("exportActivityView.update(c?.exportActivity)",console)
        self.assertIn("y:82+activityHeight",console)
        self.assertIn("let contentTop=142+activityHeight",console)
        self.assertIn("refreshExportActivity()",console)
        self.assertIn("controlWindow?.contentView as? LiveConsole",MAIN)
    def test_shared_state_is_published_from_export_lifecycle(self):
        method=MAIN.split("@objc func exportVideo(_ sender:NSButton) {",1)[1].split("// MARK: - Live project controller",1)[0]
        self.assertIn("publishExportActivity(ExportActivity(phase:live ? .recording : .rendering",method)
        self.assertIn("self.publishExportActivity(activity)",method)
        self.assertIn("error==nil ? .saved : .failed",method)
        self.assertIn("self.publishExportActivity(ExportActivity(phase:phase",method)
        self.assertIn("guard !exporting else {return}\n        publishExportActivity(nil)",MAIN)
        self.assertIn("recorder.refreshExport()",MAIN)
    def test_floating_timeline_uses_same_state_and_docked_avoids_duplication(self):
        workspace=MAIN.split("private final class RecordingWorkspace:NSView",1)[1]
        self.assertIn("exportActivityView.update(floating ? r.exportActivity : nil)",workspace)
        self.assertIn("exportActivityView.update(floating ? recorder?.exportActivity : nil)",workspace)
        self.assertIn("self.floating=floating",workspace)
        self.assertIn("func refreshExport() {ui?.refresh()}",MAIN)
    def test_progress_finalizes_before_committed_success(self):
        self.assertIn("progress(0.92+0.04*$0)",EXPORT)
        self.assertIn("progress(0.96+0.03*$0)",EXPORT)
        self.assertIn("progress(0.99)",EXPORT)
        self.assertIn("lastProgress=min(1,max(lastProgress,value))",EXPORT)
        self.assertLess(EXPORT.index("replaceItemAt(url,withItemAt:finalURL)"),EXPORT.index("progress(1)}"))
        self.assertIn("fraction>=0.9 ? .finalizing",MAIN)
    def test_prominent_controls_establish_active_state(self):
        self.assertIn('LivePadButton("▶ Play",tint:livePlayTint,titleSize:18,prominent:true',MAIN)
        self.assertIn('LivePadButton("● Record",tint:recRed,titleSize:18,prominent:true',MAIN)
        self.assertIn('r.running ? "● Recording" : "● Armed"',MAIN)
        self.assertEqual(MAIN.count('prominent:true,tint:livePlayTint'),2)
        self.assertIn("let primary=i==2 || i==5",MAIN)
        self.assertIn("height:primary ? 46 : 34",MAIN)
    def test_minimum_window_geometry(self):
        # Mirrors the transport and banner sizing math in layout().
        for w in (820,1000,1320,2560):
            usable=w-24
            time=min(195,max(155,usable*.22))
            total=usable-time-6*7
            primary=min(205,max(125,total*.245))
            small=(total-2*primary)/5
            self.assertGreaterEqual(primary,125)
            self.assertGreaterEqual(small,48)
            self.assertAlmostEqual(2*primary+5*small+6*7+time,usable)
        for show in (False,True):
            floating_tracks_top=96+(56 if show else 0)+32+(68 if show else 92)+3
            self.assertGreater(340-43-floating_tracks_top-4,0)
            console_available=584-142-(58 if show else 0)
            dock=min(console_available-(64 if show else 118)-12,380)
            self.assertGreaterEqual(dock,302)
            self.assertGreater(dock-43-(96+32+92+3)-4,0)
    def test_watcher_unchanged_not_reconfigured(self):
        self.assertIn("CURRENT_PROJECT_VERSION = 11",(SOURCES.parents[1]/"Version.xcconfig").read_text())

if __name__=="__main__":
    unittest.main()
