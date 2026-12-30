"""Offline integration checks plus native smoke test coverage on the Mac."""
import re
import unittest
from pathlib import Path

APP=Path(__file__).resolve().parents[1]
SOURCES=APP/"Error/Sources"
MAIN=(SOURCES/"main.swift").read_text()
VIDEO=(SOURCES/"VideoExporter.swift").read_text()
MEDIA=(SOURCES/"VisualMedia.swift").read_text()
SMOKE=(SOURCES/"NativeSmokeTest.swift").read_text()

class VisualMediaTests(unittest.TestCase):
    def test_xcode_compiles_video_source(self):
        project=(APP/"Error.xcodeproj/project.pbxproj").read_text()
        source_id=re.search(r'([A-F0-9]{24}) = \{isa = PBXFileReference;[^\n]+path = VisualMedia.swift;',project)[1]
        build_id=re.search(r'([A-F0-9]{24}) /\* VisualMedia.swift in Sources \*/ = \{isa = PBXBuildFile; fileRef = '+source_id,project)[1]
        self.assertRegex(project,r'isa = PBXSourcesBuildPhase;[^\n]*'+build_id)
        self.assertRegex(project,r'path = Sources;[^\n]*'+source_id)
    def test_swift_and_metal_parameter_layout_agree(self):
        swift=re.search(r'struct Params \{(.*?)\n\}',MAIN,re.S)[1]
        swift_fields=re.findall(r'var\s+(\w+)\s*:\s*(Float|Int32)\b',swift)
        metal=re.search(r'struct Params \{([^}]+)\};',MAIN)[1]
        metal_fields=[]
        for declaration in metal.split(";"):
            if not declaration.strip():continue
            kind,names=declaration.strip().split(maxsplit=1)
            metal_fields.extend((name.strip(),"Float" if kind=="float" else "Int32") for name in names.split(","))
        self.assertEqual(swift_fields,metal_fields)
        self.assertEqual(swift_fields[-1],("sourceMix","Float"))
    def test_studio_camera_no_longer_blocked(self):
        start=MAIN.split("@discardableResult func start()->Bool {",1)[1].split("func dockView()",1)[0]
        self.assertNotIn("!c.renderer.cameraEnabled",start)
        self.assertIn("c.renderer.microphoneEnabled=false",start)
        self.assertIn("c.renderer.capture.stop(.audio)",start)
        self.assertNotIn("Stop live inputs first",MAIN)
        camera=MAIN.split("@objc func toggleCamera",1)[1].split("@objc func toggleMicrophone",1)[0]
        self.assertNotIn("!recorder.active",camera)
    def test_video_file_is_visual_only(self):
        self.assertIn("AVAssetReaderTrackOutput(track:track",MEDIA)
        self.assertIn("AVAssetReaderVideoCompositionOutput(videoTracks:[track]",MEDIA)
        self.assertNotIn("mediaType:.audio",MEDIA)
        self.assertIn("audioURL:liveMic ? nil : audioURL",MAIN)
        self.assertIn("if !microphone,let soundtrack=audioURL",VIDEO)
        self.assertIn("mergeAudio(videoURL:intermediate,audioURL:microphoneURL",VIDEO)
    def test_recording_uses_music_clock_and_closes_on_transport(self):
        self.assertIn("cameraWriter=try CameraTakeWriter(folder:takeFolder,start:t,first:frame)",MAIN)
        self.assertIn("cameraWriter?.append(frame,at:t)",MAIN)
        self.assertIn("let now=player.currentTime",MAIN)
        self.assertIn("finishCameraTake(at:time);lastTouch",MAIN)
        self.assertIn("finishCameraTake(at:clock())",MAIN)
        self.assertIn("finishCameraTake(at:time)",MAIN)
        self.assertIn("startSession(atSourceTime:.zero)",MEDIA)
        self.assertIn("withPresentationTime:CMTime(seconds:stamp",MEDIA)
    def test_project_has_legacy_compatible_media_and_latest_take_precedence(self):
        self.assertIn("var visualFilePath:String? = nil",MAIN)
        self.assertIn("var cameraTakes:[CameraTake]? = nil",MAIN)
        self.assertIn("cameraTakes?.last(where:{$0.contains(time)})",MAIN)
        self.assertIn("time:time-take.start,loop:false",MAIN)
        self.assertIn("legacyDecoded.validated()",SMOKE)
        self.assertIn("overlap.frame(at:0.20)",SMOKE)
    def test_automation_and_export_use_same_source_sampling(self):
        self.assertIn("visualSample:visualSample(at:time,kind:kind",MAIN)
        self.assertIn("if let sample=a.visualSample {return movieReader.frame(sample)}",MAIN)
        self.assertIn("if let sample=automation.visualSample",VIDEO)
        self.assertIn("camera=try movieReader.frame(sample)",VIDEO)
        self.assertIn("let liveCapture=project==nil",VIDEO)
        self.assertIn("let liveCamera=performance==nil",MAIN)
        self.assertIn("params.sourceMode=0",VIDEO)
    def test_render_overlay_preserves_non_internal_post_processing(self):
        self.assertIn("if(abs(u.sourceMode-3.0)<0.25)",MAIN)
        self.assertIn("u.sourceMode>4.5",MAIN)
        self.assertIn("if(u.sourceMode>3.5)",MAIN)
        self.assertIn("if(abs(u.sourceMode-3.0)>0.25)",MAIN)
        self.assertIn("reopened.frame(at:0.40).params.sourceMode==5",SMOKE)
    def test_preview_decodes_off_main_and_coalesces(self):
        self.assertIn('DispatchQueue(label:"error.video.preview"',MEDIA)
        self.assertIn("pending=sample",MEDIA)
        self.assertIn("pending=nil;decoding=request",MEDIA)
        self.assertIn("queue.async",MEDIA)
        self.assertIn("let movieReader:VisualMoviePreview",MAIN)
        self.assertIn("movieReader.revision",MAIN)
        self.assertIn("let movieReader=VisualMovieReader(device:device)",VIDEO)
    def test_ui_controls_and_video_timeline(self):
        for token in ("visualSourcePopup","videoFileButton","cameraOverlay","cameraMix","videoLoopToggle","sourceKind","sourceWarp","sourceOverlay","sourceStrength","sourceMirror","sourceMix","sourceLoop","currentCameraInterval","recText(\"VIDEO\"","LivePadButton(\"Source\""):
            self.assertIn(token,MAIN)
        self.assertIn('filter.addItems(withTitles:["Recorded tracks","All parameters","Motion","Colour","Halftone","3D","Liquid","Post FX","Video"])',MAIN)
    def test_native_smoke_covers_actual_camera_decoder_and_music_render(self):
        for token in ("VisualMovieReader(device:device)","CameraTakeWriter(folder:folder","raw.tracks(withMediaType:.audio).isEmpty","project:reopened","visualResult.tracks(withMediaType:.audio).count==1"):
            self.assertIn(token,SMOKE)

if __name__=="__main__":unittest.main()
