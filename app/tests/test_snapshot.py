"""Offline source integration checks for native and custom PNG snapshots."""
import re
import unittest
from pathlib import Path

APP=Path(__file__).resolve().parents[1]
MAIN=(APP/"Error/Sources/main.swift").read_text()
SNAP=(APP/"Error/Sources/Snapshot.swift").read_text()
NATIVE=(APP/"Error/Sources/NativeSmokeTest.swift").read_text()

class SnapshotTests(unittest.TestCase):
    def test_native_target_compiles_snapshot_source(self):
        project=(APP/"Error.xcodeproj/project.pbxproj").read_text()
        source=re.search(r"([A-F0-9]{24}) = \{isa = PBXFileReference;[^\n]+path = Snapshot.swift;",project)[1]
        build=re.search(r"([A-F0-9]{24}) /\* Snapshot.swift in Sources \*/ = \{isa = PBXBuildFile; fileRef = "+source,project)[1]
        self.assertRegex(project,r"isa = PBXSourcesBuildPhase;[^\n]*"+build)
        self.assertRegex(project,r"path = Sources;[^\n]*"+source)
    def test_native_reads_final_metal_composite(self):
        self.assertIn("view.framebufferOnly=false",MAIN)
        self.assertIn("let output=drawable.texture",MAIN)
        self.assertIn("latestSnapshotTexture=native",MAIN)
        self.assertIn("blit.copy(from:output",MAIN)
        self.assertIn("to:native,destinationSlice",MAIN)
        self.assertIn("guard let native=latestSnapshotTexture",MAIN)
        self.assertIn("texture=native",MAIN)
        self.assertIn("SnapshotReadback(device:device,command:command,texture:texture)",MAIN)
        self.assertNotIn("cacheDisplayInRect",SNAP)
    def test_output_tracks_backing_resolution(self):
        view=MAIN.split("final class InteractiveView: MTKView",1)[1].split("struct GeometrySettings",1)[0]
        self.assertIn("convertToBacking(bounds).size",view)
        self.assertIn("if drawableSize != target {drawableSize=target}",view)
        for callback in ("setFrameSize","viewDidMoveToWindow","viewDidChangeBackingProperties","layout"):
            body=view.split("override func "+callback+"(",1)[1].split("override func",1)[0]
            self.assertIn("syncDrawableToBacking()",body)
        self.assertIn("view.autoResizeDrawable=false",MAIN)
        draw=MAIN.split("func draw(in view: MTKView)",1)[1].split("buffer.present(drawable)",1)[0]
        self.assertIn("frameRenderer.encode(buffer,output:output",draw)
        self.assertIn("let output=drawable.texture",draw)
        self.assertLess(draw.index("frameRenderer.encode(buffer"),draw.index("blit.copy(from:output"))
        self.assertIn("sourceSize:MTLSize(width:output.width,height:output.height,depth:1)",draw)
    def test_pixelation_is_neutral_at_minimum_even_with_audio(self):
        self.assertIn("} else if (u.pixelation>1.01) {",MAIN)
        self.assertIn("float pix=u.pixelation*(1.0+reactive*bass*3.0)",MAIN)
        self.assertIn("cleanPixels==bassPixels,cleanPixels != coarsePixels",NATIVE)
    def test_custom_uses_same_frozen_scene_and_isolated_renderer(self):
        self.assertIn("latestSnapshotScene=SnapshotScene(params:params,liquid:liquid,packed:packed,geometry:geom,camera:camera",MAIN)
        snippet=MAIN.split("func makeSnapshot(custom:",1)[1].split("private func snapshotTarget",1)[0]
        self.assertIn("frameLock.lock()",snippet)
        self.assertIn("let still=FrameRenderer(device:device,pipelines:pipelines)",snippet)
        self.assertIn("frame.encode(command,output:target,renderer:still)",snippet)
        self.assertIn("p.aspect=Float(output.width)/Float(output.height)",SNAP)
        self.assertIn("historyOverride:history",SNAP)
        self.assertNotIn("liquidSimulation.advance",snippet)
        self.assertNotIn("currentParams(",snippet)
        self.assertNotIn("visualSourceFrame(",snippet)
        self.assertIn("historySpare=postHistory;postHistory=next",MAIN)
        self.assertIn("float2 hp=all(hs==sz) ? p : (p+0.5)*hs/sz-0.5",MAIN)
    def test_png_format_and_gpu_readback(self):
        for token in ("CGImageDestinationCreateWithURL","UTType.png.identifier","CGColorSpace.sRGB","CGBitmapInfo.byteOrder32Little","CGImageAlphaInfo.noneSkipFirst","destinationBytesPerRow:stride","command.waitUntilCompleted()","FileManager.default.moveItem(at:temporary,to:url)"):
            self.assertIn(token,SNAP)
        self.assertIn("(size.width*4+255)/256*256",SNAP)
        for w in (1,3,127,1920,3840,7680,8192):
            stride=(w*4+255)//256*256
            self.assertEqual(stride%256,0)
            self.assertGreaterEqual(stride,w*4)
        self.assertIn('UUID().uuidString.prefix(8)',SNAP)
    def test_preferences_and_first_capture_before_folder_picker(self):
        for key in ("outputSize","rememberFolder","folder","width","height"):
            self.assertIn("Error.Snapshot."+key,SNAP)
        self.assertIn("if !draft.rememberFolder {draft.folder=nil}",SNAP)
        method=MAIN.split("@objc func saveSnapshot(_ sender:Any?)",1)[1].split("var exportButton",1)[0]
        self.assertLess(method.index("renderer.makeSnapshot("),method.index("SnapshotPreferences.chooseFolder"))
        self.assertIn("snapshotPreferences.rememberFolder ? snapshotPreferences.folder : nil",method)
        self.assertIn("snapshotPreferences.folder=destinationFolder;snapshotPreferences.store()",method)
        self.assertIn("DispatchQueue.global(qos:.userInitiated).async",method)
    def test_controls_shortcut_and_clean_output(self):
        for token in ('keyEquivalentModifierMask=[.command,.shift]','keyEquivalentModifierMask=[.command,.option]','snapshotQuickButton.isHidden=true','snapshotQuickButton.isHidden=scroll.isHidden','snapshot.onTap=', 'LiveCard("Snapshot")'):
            self.assertIn(token,MAIN)
        self.assertIn("guard !snapshotBusy,!exporting",MAIN)
        self.assertIn("guard !exporting,!snapshotBusy",MAIN)
        self.assertIn("c.exporting || c.snapshotBusy",MAIN)
    def test_native_smoke_custom_snapshot_binding_is_distinct_from_encoding(self):
        # Xcode rejected v0.1.8 because both let bindings occupied the same do block.
        encoding=re.search(r"let (\w+)=ExportEncoding\(codec:\.hevc,quality:\.custom,",NATIVE)
        snapshot=re.search(r"let (\w+)=try SnapshotReadback\(device:device,command:customCommand,",NATIVE)
        self.assertIsNotNone(encoding)
        self.assertIsNotNone(snapshot)
        self.assertNotEqual(encoding[1],snapshot[1])
        self.assertIn("size:"+snapshot[1]+".size",NATIVE)
        self.assertIn("try "+snapshot[1]+".save(to:customURL)",NATIVE)
    def test_native_smoke_uses_real_png_and_feedback(self):
        for token in ("redPNG.pixelsWide==3","colour.redComponent>0.95","art.pixelsWide==127","preview.lastInputHistory","scene.encode(customCommand"):
            self.assertIn(token,NATIVE)

if __name__=="__main__":unittest.main()
