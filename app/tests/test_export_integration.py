"""Offline source integration checks; native settings and rendering tests run on macOS."""
import re
import unittest
from pathlib import Path

APP=Path(__file__).resolve().parents[1]
SOURCE=APP/"Error/Sources"

class ExportIntegrationTests(unittest.TestCase):
    def test_xcode_compiles_settings_source(self):
        project=(APP/"Error.xcodeproj/project.pbxproj").read_text()
        source_id=re.search(r'([A-F0-9]{24}) = \{isa = PBXFileReference;[^\n]+path = ExportSettings.swift;',project)[1]
        build_id=re.search(r'([A-F0-9]{24}) /\* ExportSettings.swift in Sources \*/ = \{isa = PBXBuildFile; fileRef = '+source_id,project)[1]
        self.assertRegex(project,r'isa = PBXSourcesBuildPhase;[^\n]*'+build_id)
        self.assertRegex(project,r'path = Sources;[^\n]*'+source_id)
    def test_studio_and_live_share_settings(self):
        s=(SOURCE/"main.swift").read_text()
        self.assertIn('controls?.exportVideo(NSButton())',s)
        method=s.split('@objc func exportVideo(_ sender:NSButton) {',1)[1].split('// MARK: - Live project controller',1)[0]
        for member in ('width','height','fps','duration'):
            self.assertIn('request.'+member,method)
        self.assertIn('dialog.run(project:performance != nil)',method)
        self.assertIn('encoding:request.encoding',method)
        self.assertIn('project:performance',method)
        self.assertIn('request.encoding.codec.fileExtension',method)
        self.assertIn('request.encoding.codec.isProRes ? [.quickTimeMovie] : [.mpeg4Movie]',method)
        self.assertNotIn('exportDuration.stringValue=String(format:"%.6f",p.duration)',method)
    def test_encoder_propagates_container_and_options(self):
        s=(SOURCE/"VideoExporter.swift").read_text()
        self.assertIn('encoding.videoSettings(width:width,height:height,fps:fps)',s)
        self.assertIn('AVAssetWriter(outputURL:intermediate,fileType:fileType)',s)
        self.assertIn('finalURL:finalURL,scratch:scratch,fileType:fileType',s)
        self.assertIn('sourceFormatHint:hint',s)
        self.assertIn('let intermediate=microphone ? scratch.appendingPathComponent("video."+ext) : finalURL',s)
        self.assertIn('exportAsset(mux,to:finalURL,type:fileType',s)
        self.assertIn('AVAssetExportPresetPassthrough',s)
        self.assertNotIn('outputURL:intermediate,fileType:.mp4',s)
    def test_native_smoke_checks_actual_export_dimensions_and_timing(self):
        s=(SOURCE/"NativeSmokeTest.swift").read_text()
        for item in ('encoding:avc','track.naturalSize.width','track.naturalSize.height','track.nominalFrameRate','result.duration','custom.bitRate','pro.codec.fileType','request.frameCount'):
            self.assertIn(item,s)
    def test_original_procedural_functions_unchanged(self):
        import hashlib
        source=(SOURCE/"main.swift").read_text()
        shader=re.search(r'float hash2\(float2 p\)(.*?)float3 sourceColor',source,re.S)[0].rsplit('float3 sourceColor',1)[0]
        self.assertEqual(hashlib.sha256(shader.encode()).hexdigest(),SHADER_SHA)

# Preserve the original procedural field while extending the visual compositor.
SHADER_SHA="38694c86fcd6a028ecba3fcf4a13ba0973267269a0b87977667d8298ad17aaa3"

if __name__=="__main__":unittest.main()
