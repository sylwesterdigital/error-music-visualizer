import Foundation
import Metal
import AppKit
import AVFoundation
import Darwin

enum NativeSmokeTest {
    static func run()->Int32 {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("error-smoke-"+UUID().uuidString,isDirectory:true)
        defer {try? FileManager.default.removeItem(at:folder)}
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            guard let device=MTLCreateSystemDefaultDevice() else {throw NSError(domain:"ErrorSmoke",code:1,userInfo:[NSLocalizedDescriptionKey:"No Metal device available"])}
            let pipelines=try FramePipelines(device:device,format:.bgra8Unorm)
            let params=Params(time:0,speed:0.1,turbulence:1.4,scale:1.2,aspect:1,mode:8,mouseX:0.5,mouseY:0.5,mouseDown:0,mouseActive:0,nextMode:8,blend:0,fadeSeconds:0,fadeRed:0,fadeGreen:0,fadeBlue:0)
            // A silent PCM fixture tests native audio encoding/mux, not musical content.
            let audioURL=folder.appendingPathComponent("silence.caf")
            do {
                guard let format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:2),
                      let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:28800),
                      let data=buffer.floatChannelData else {throw NSError(domain:"ErrorSmoke",code:2)}
                buffer.frameLength=28800
                for i in 0..<2 {memset(data[i],0,Int(buffer.frameLength)*MemoryLayout<Float>.size)}
                let file=try AVAudioFile(forWriting:audioURL,settings:format.settings)
                try file.write(from:buffer)
            }
            let output=folder.appendingPathComponent("smoke.mp4")
            var finished=false
            var failure:String?
            VideoExporter.render(device:device,pipelines:pipelines,settings:params,liquidSettings:LiquidSettings(),
                                 geometry:GeometrySettings(),postFX:PostFXSettings(),capture:nil,microphone:false,
                                 width:128,height:128,fps:20,duration:0.6,url:output,audioURL:audioURL,
                                 fadeSeconds:0,fadeColor:.black,progress:{_ in},completion:{error in failure=error;finished=true})
            let deadline=Date().addingTimeInterval(180)
            while !finished && Date()<deadline {_=RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.05))}
            if !finished {VideoExporter.cancel();throw NSError(domain:"ErrorSmoke",code:3,userInfo:[NSLocalizedDescriptionKey:"Export smoke test timed out"])}
            if let failure=failure {throw NSError(domain:"ErrorSmoke",code:4,userInfo:[NSLocalizedDescriptionKey:failure])}
            let result=AVURLAsset(url:output)
            guard !result.tracks(withMediaType:.video).isEmpty,!result.tracks(withMediaType:.audio).isEmpty,
                  CMTimeGetSeconds(result.duration)>0.4 else {throw NSError(domain:"ErrorSmoke",code:5,userInfo:[NSLocalizedDescriptionKey:"Native export missing expected video or audio"])}
            print("PASS: Metal pipeline, native MP4 encoder and AAC soundtrack")
            return 0
        } catch {
            fputs("SELF-TEST FAILED: \(error.localizedDescription)\n",stderr)
            return 1
        }
    }
}
