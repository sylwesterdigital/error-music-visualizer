"""Verify space planning and one-movie soundtrack export source integration."""
import math
import re
import unittest
from pathlib import Path

SOURCE=Path(__file__).resolve().parents[1]/"Error/Sources"
SETTINGS=(SOURCE/"ExportSettings.swift").read_text()
VIDEO=(SOURCE/"VideoExporter.swift").read_text()
MAIN=(SOURCE/"main.swift").read_text()

class DiskExportTests(unittest.TestCase):
    def test_single_staged_movie_for_linked_music(self):
        self.assertIn('let intermediate=microphone ? scratch.appendingPathComponent("video."+ext) : finalURL',VIDEO)
        self.assertIn('if !microphone,let soundtrack=audioURL',VIDEO)
        self.assertIn('try prepareAAC(audioURL:soundtrack',VIDEO)
        self.assertIn('AVAssetWriterInput(mediaType:.audio,outputSettings:nil,sourceFormatHint:hint)',VIDEO)
        self.assertIn('AVAssetReaderTrackOutput(track:track,outputSettings:nil)',VIDEO)
        self.assertIn('guard self.input.append(sample)',VIDEO)
        self.assertIn('writer.add(aacInput)',VIDEO)
        self.assertRegex(VIDEO,r'if microphone\s*\{\s*try mergeAudio\(videoURL:intermediate,audioURL:microphoneURL')
        self.assertNotIn('shouldOptimizeForNetworkUse=true',VIDEO)
    def test_audio_finishes_before_writer(self):
        render=VIDEO.split('static func render(',1)[1]
        self.assertLess(render.index('try soundtrack?.start(writer:writer)'),render.index('for frame in 0..<total'))
        self.assertLess(render.index('videoInput.markAsFinished()'),render.index('try soundtrack?.finish()'))
        self.assertLess(render.index('try soundtrack?.finish()'),render.index('try finalize(writer)'))
        self.assertIn('defer {soundtrack?.stopAndWait()}',render)
        self.assertIn('try soundtrack?.checkFailure()',render)
        self.assertIn('input.isReadyForMoreMediaData',VIDEO)
        self.assertIn('group.wait(timeout:.now()+0.1)',VIDEO)
    def test_destination_capacity_and_early_warning(self):
        self.assertIn('attributesOfFileSystem(forPath:directory.path)',SETTINGS)
        self.assertIn('volumeAvailableCapacity',SETTINGS)
        self.assertIn('let destination=url.deletingLastPathComponent()',MAIN)
        self.assertIn('ExportStorageEstimate.available(at:destination)',MAIN)
        self.assertLess(MAIN.index('alert.messageText="Low export disk space"'),MAIN.index('exporting=true'))
        self.assertIn('free>=ExportStorageEstimate.minimumFree',MAIN)
        self.assertIn('try requireFreeSpace(scratch)',VIDEO)
        self.assertIn('now-lastSpaceCheck>=1',VIDEO)
    def test_disk_full_diagnostics_and_cleanup(self):
        for term in ('ENOSPC','fileWriteOutOfSpace','AVError.Code.diskFull','NSUnderlyingErrorKey','Available at failure','Recommended working space'):
            self.assertIn(term,VIDEO)
        self.assertIn('try? FileManager.default.removeItem(at:scratch)',VIDEO)
        self.assertLess(VIDEO.index('try finalize(writer)'),VIDEO.index('replaceItemAt(url,withItemAt:finalURL)'))
    def test_storage_estimate_for_reported_4k60_case(self):
        # Mirrors the documented estimation arithmetic for the screenshot's duration.
        seconds=round(221.207*60)/60
        video=2160*3840*60*0.4*seconds/8
        audio=320_000*seconds/8
        final=(video+audio)*1.015
        direct=(final+audio)*1.20+256*1024*1024
        mic=(final+video+seconds*384_000+audio)*1.20+256*1024*1024
        self.assertGreater(final,5_000_000_000)
        self.assertLess(final,6_000_000_000)
        self.assertGreater(mic,direct+6_000_000_000)
        self.assertLess(direct,mic)
        self.assertIn('liveMicrophone ? video+seconds*384_000+audio : audio',SETTINGS)
        self.assertIn('Recommended free space:',SETTINGS)
        self.assertIn('videoRate=reference*pixelRate/62_208_000.0',SETTINGS)
    def test_estimate_and_native_mux_smoke(self):
        native=(SOURCE/"NativeSmokeTest.swift").read_text()
        self.assertIn('directSpace.workingBytes<micSpace.workingBytes',native)
        self.assertIn('soundtrack.timeRange.duration',native)
        self.assertIn('soundtrack.timeRange.start',native)
        self.assertIn('abs($0-0.02)',native)

if __name__=="__main__":unittest.main()
