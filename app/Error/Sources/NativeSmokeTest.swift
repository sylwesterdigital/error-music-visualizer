import Foundation
import Metal
import AppKit
import AVFoundation
import CoreMedia
import Darwin

enum NativeSmokeTest {
    static func run()->Int32 {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("error-smoke-"+UUID().uuidString,isDirectory:true)
        defer {try? FileManager.default.removeItem(at:folder)}
        do {
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
#if ERROR_SPARKLE
            guard let key = Bundle.main.object(forInfoDictionaryKey:"SUPublicEDKey") as? String,
                  Data(base64Encoded:key)?.count == 32,
                  Bundle.main.object(forInfoDictionaryKey:"SURequireSignedFeed") as? Bool == true,
                  Bundle.main.object(forInfoDictionaryKey:"SUVerifyUpdateBeforeExtraction") as? Bool == true,
                  Bundle.main.object(forInfoDictionaryKey:"SUFeedURL") as? String == "https://github.com/sylwesterdigital/error-music-visualizer/releases/latest/download/appcast.xml" else {
                throw NSError(domain:"ErrorSmoke",code:7,userInfo:[NSLocalizedDescriptionKey:"Sparkle trust configuration missing"])
            }
#endif
            // Verify requested codec/container combinations and the bitrate
            // model without requiring optional hardware encoders.
            let avc=ExportEncoding(codec:.h264,quality:.balanced,customMbps:16)
            let hevc=ExportEncoding(codec:.hevc,quality:.balanced,customMbps:16)
            let custom=ExportEncoding(codec:.hevc,quality:.custom,customMbps:12.5)
            let pro=ExportEncoding(codec:.proResHQ,quality:.custom,customMbps:16)
            let request=ExportRequest(width:1920,height:1080,fps:30,duration:1.25,matchSource:false,encoding:custom)
            guard ExportCodec.automatic.resolved(width:7680,height:4320) == .hevc,
                  ExportCodec.automatic.resolved(width:1920,height:1080) == .h264,
                  avc.codec.fileType == .mp4,hevc.codec.fileExtension == "mp4",
                  pro.codec.fileType == .mov,pro.codec.fileExtension == "mov",
                  pro.videoSettings(width:1920,height:1080,fps:30)[AVVideoCompressionPropertiesKey] == nil,
                  custom.bitRate(width:1920,height:1080,fps:30) == 12_500_000,
                  (hevc.bitRate(width:1920,height:1080,fps:60) ?? 0)<(avc.bitRate(width:1920,height:1080,fps:60) ?? 0),
                  request.frameCount==38,abs(request.actualDuration-38.0/30.0)<0.000001 else {
                throw NSError(domain:"ErrorSmoke",code:6,userInfo:[NSLocalizedDescriptionKey:"Export settings validation failed"])
            }
            let diskRequest=ExportRequest(width:2160,height:3840,fps:60,duration:221.207,matchSource:true,encoding:ExportEncoding(codec:.h264,quality:.maximum,customMbps:16))
            let directSpace=ExportStorageEstimate(request:diskRequest,hasAudio:true,liveMicrophone:false)
            let micSpace=ExportStorageEstimate(request:diskRequest,hasAudio:true,liveMicrophone:true)
            guard directSpace.finalBytes>5_000_000_000,directSpace.workingBytes<micSpace.workingBytes,
                  directSpace.workingBytes>directSpace.finalBytes,
                  ExportStorageEstimate.available(at:folder) != nil else {
                throw NSError(domain:"ErrorSmoke",code:9,userInfo:[NSLocalizedDescriptionKey:"Storage estimates failed"])
            }
            guard let device=MTLCreateSystemDefaultDevice() else {throw NSError(domain:"ErrorSmoke",code:1,userInfo:[NSLocalizedDescriptionKey:"No Metal device available"])}
            let pipelines=try FramePipelines(device:device,format:.bgra8Unorm)
            let params=Params(time:0,speed:0.1,turbulence:1.4,scale:1.2,aspect:1,mode:8,mouseX:0.5,mouseY:0.5,mouseDown:0,mouseActive:0,nextMode:8,blend:0,fadeSeconds:0,fadeRed:0,fadeGreen:0,fadeBlue:0)
            // Native snapshot verification: known BGRA values, exact dimensions,
            // unique filenames, and an independent higher-resolution still.
            guard let snapshotQueue=device.makeCommandQueue() else {throw SnapshotError.encoding}
            let known=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:3,height:2,mipmapped:false)
            known.storageMode = .shared;known.usage = .shaderRead
            guard let red=device.makeTexture(descriptor:known),let redCommand=snapshotQueue.makeCommandBuffer() else {throw SnapshotError.allocation}
            let rgbaBytes:[UInt8]=Array(repeating:[0,0,255,255] as [UInt8],count:6).flatMap{$0}
            rgbaBytes.withUnsafeBytes {raw in
                red.replace(region:MTLRegionMake2D(0,0,3,2),mipmapLevel:0,withBytes:raw.baseAddress!,bytesPerRow:12)
            }
            let redReadback=try SnapshotReadback(device:device,command:redCommand,texture:red)
            redCommand.commit()
            let redURL=SnapshotReadback.destination(in:folder,size:redReadback.size)
            try redReadback.save(to:redURL)
            guard let redPNG=NSBitmapImageRep(data:try Data(contentsOf:redURL)),redPNG.pixelsWide==3,redPNG.pixelsHigh==2,
                  let colour=redPNG.colorAt(x:0,y:0)?.usingColorSpace(.deviceRGB),colour.redComponent>0.95,colour.blueComponent<0.05 else {
                throw NSError(domain:"ErrorSmoke",code:10,userInfo:[NSLocalizedDescriptionKey:"PNG dimensions or BGRA channel order incorrect"])
            }
            // Exercise actual temporal history from a preview-sized render and
            // the independent custom resolution path.
            let preview=FrameRenderer(device:device,pipelines:pipelines,retainInputHistory:true)
            let drops=LiquidSimulation()
            let packed=drops.state.drops+drops.state.trails
            var fx=PostFXSettings();fx.amounts[11]=0.65
            func target(_ w:Int,_ h:Int)throws->MTLTexture {
                let d=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
                d.storageMode = .private;d.usage = .renderTarget
                guard let texture=device.makeTexture(descriptor:d) else {throw SnapshotError.allocation}
                return texture
            }
            // At the minimum pixelation setting the bass band alone must not
            // change even one rendered pixel. Explicit pixelation still works.
            // Width 128 makes the readback stride exact (no padding to compare).
            func pixelationProbe(_ settings:Params)throws->Data {
                let probeTarget=try target(128,96)
                let probeRenderer=FrameRenderer(device:device,pipelines:pipelines)
                guard let probeCommand=snapshotQueue.makeCommandBuffer(),
                      probeRenderer.encode(probeCommand,output:probeTarget,params:settings,
                                           liquid:LiquidSettings(),packed:packed,geometry:GeometrySettings(),camera:nil) else {
                    throw SnapshotError.encoding
                }
                let probeReadback=try SnapshotReadback(device:device,command:probeCommand,texture:probeTarget)
                probeCommand.commit();probeCommand.waitUntilCompleted()
                guard probeCommand.status == .completed else {throw SnapshotError.encoding}
                return Data(bytes:probeReadback.buffer.contents(),count:probeReadback.bytesPerRow*probeReadback.size.height)
            }
            var cleanProbe=params;cleanProbe.aspect=128.0/96.0;cleanProbe.time=1
            let cleanPixels=try pixelationProbe(cleanProbe)
            var bassProbe=cleanProbe;bassProbe.audioReactive=1;bassProbe.audioBass=1
            let bassPixels=try pixelationProbe(bassProbe)
            bassProbe.pixelation=24
            let coarsePixels=try pixelationProbe(bassProbe)
            guard cleanPixels==bassPixels,cleanPixels != coarsePixels else {
                throw NSError(domain:"ErrorSmoke",code:12,userInfo:[NSLocalizedDescriptionKey:"Pixelation bypass or explicit pixelation failed"])
            }
            print("PASS: Pixelation bypass with audio and intentional pixelation")
            let small=try target(64,32)
            var frozen=params;frozen.aspect=2
            for i in 0..<2 {
                frozen.time=Float(i)+0.25
                guard let command=snapshotQueue.makeCommandBuffer(),
                      preview.encode(command,output:small,params:frozen,liquid:LiquidSettings(),packed:packed,
                                     geometry:GeometrySettings(),camera:nil,postFX:fx) else {throw SnapshotError.encoding}
                command.commit();command.waitUntilCompleted()
                guard command.status == .completed else {throw SnapshotError.encoding}
            }
            guard let history=preview.lastInputHistory else {throw SnapshotError.encoding}
            let scene=SnapshotScene(params:frozen,liquid:LiquidSettings(),packed:packed,geometry:GeometrySettings(),
                                    camera:nil,postFX:fx,history:history,size:SnapshotSize(width:64,height:32))
            let enlarged=try target(127,83)
            let still=FrameRenderer(device:device,pipelines:pipelines)
            guard let customCommand=snapshotQueue.makeCommandBuffer(),
                  scene.encode(customCommand,output:enlarged,renderer:still) else {throw SnapshotError.encoding}
            let customSnapshot=try SnapshotReadback(device:device,command:customCommand,texture:enlarged)
            customCommand.commit()
            let customURL=SnapshotReadback.destination(in:folder,size:customSnapshot.size)
            try customSnapshot.save(to:customURL)
            guard let art=NSBitmapImageRep(data:try Data(contentsOf:customURL)),art.pixelsWide==127,art.pixelsHigh==83 else {
                throw NSError(domain:"ErrorSmoke",code:11,userInfo:[NSLocalizedDescriptionKey:"Custom-size PNG render failed"])
            }
            print("PASS: Native PNG channel order, exact dimensions and independent temporal snapshot")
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
            var exportProgress:[Double]=[]
            VideoExporter.render(device:device,pipelines:pipelines,settings:params,liquidSettings:LiquidSettings(),
                                 geometry:GeometrySettings(),postFX:PostFXSettings(),capture:nil,microphone:false,
                                 width:128,height:128,fps:20,duration:0.6,url:output,audioURL:audioURL,
                                 fadeSeconds:0,fadeColor:.black,encoding:avc,progress:{value in exportProgress.append(value)},completion:{error in failure=error;finished=true})
            let deadline=Date().addingTimeInterval(180)
            while !finished && Date()<deadline {_=RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.05))}
            if !finished {VideoExporter.cancel();throw NSError(domain:"ErrorSmoke",code:3,userInfo:[NSLocalizedDescriptionKey:"Export smoke test timed out"])}
            if let failure=failure {throw NSError(domain:"ErrorSmoke",code:4,userInfo:[NSLocalizedDescriptionKey:failure])}
            guard exportProgress.last==1,
                  exportProgress.contains(where:{abs($0-0.9)<0.000001}),
                  exportProgress.contains(where:{abs($0-0.92)<0.000001}),
                  exportProgress.contains(where:{abs($0-0.02)<0.000001}),
                  exportProgress.contains(where:{abs($0-0.99)<0.000001}),
                  zip(exportProgress,exportProgress.dropFirst()).allSatisfy({pair in pair.0<=pair.1+0.000001}),
                  !ExportActivity(phase:.saved,fileName:"smoke.mp4",fraction:1).active,
                  ExportActivity(phase:.finalizing,fileName:"smoke.mp4",fraction:0.92).percent==92 else {
                throw NSError(domain:"ErrorSmoke",code:8,userInfo:[NSLocalizedDescriptionKey:"Export progress lifecycle failed"])
            }
            let result=AVURLAsset(url:output)
            guard let track=result.tracks(withMediaType:.video).first,
                  let soundtrack=result.tracks(withMediaType:.audio).first,
                  abs(CMTimeGetSeconds(soundtrack.timeRange.duration)-0.6)<0.11,
                  abs(CMTimeGetSeconds(soundtrack.timeRange.start))<0.11,
                  abs(track.naturalSize.width-128)<0.1,abs(track.naturalSize.height-128)<0.1,
                  abs(track.nominalFrameRate-20)<0.1,
                  abs(CMTimeGetSeconds(result.duration)-0.6)<0.11 else {
                throw NSError(domain:"ErrorSmoke",code:5,userInfo:[NSLocalizedDescriptionKey:"Native export missing expected video, audio, resolution, FPS or duration"])
            }
            print("PASS: Storage estimates, single-movie Metal/MP4 export and AAC soundtrack")
            // Use the tiny rendered fixture as synthetic camera pixels. No
            // camera permission, network, or copyrighted music is involved.
            let decoder=VisualMovieReader(device:device)
            let decoded=try decoder.frame(VisualSample(url:output,time:0.05,loop:true))
            let looped=try decoder.frame(VisualSample(url:output,time:0.65,loop:true))
            guard decoded.texture.width==128,looped.texture.height==128 else {
                throw VisualMediaError.invalid("Visual video decoder smoke test failed")
            }
            let camera=try CameraTakeWriter(folder:folder,start:0.10,first:decoded)
            for i in 0..<6 {
                let time=Double(i)/30.0
                let f=try decoder.frame(VisualSample(url:output,time:time,loop:false))
                let readyDeadline=Date().addingTimeInterval(5)
                var accepted=false
                repeat {
                    accepted=try camera.append(f,at:0.10+time)
                    if !accepted {Thread.sleep(forTimeInterval:0.01)}
                } while !accepted && Date()<readyDeadline
                guard accepted else {throw VisualMediaError.invalid("Camera take encoder did not accept the fixture frame")}
            }
            guard let take=try camera.finish(at:0.30) else {throw VisualMediaError.invalid("Camera take fixture was empty")}
            let raw=AVURLAsset(url:URL(fileURLWithPath:take.path))
            guard !raw.tracks(withMediaType:.video).isEmpty,raw.tracks(withMediaType:.audio).isEmpty else {
                throw VisualMediaError.invalid("Camera take must contain only video")
            }
            var project=AutomationProject(name:"Visual smoke",audioPath:audioURL.path,duration:0.6,
                                          baseline:["sourceKind":1,"sourceWarp":1,"sourceMirror":0,"sourceMix":0.8],
                                          visualFilePath:output.path,cameraTakes:[take])
            project.write("sourceKind",time:0.12,value:2,ramp:false)
            project.write("sourceKind",time:0.32,value:1,ramp:false)
            project.write("sourceOverlay",time:0.36,value:1,ramp:false)
            project.write("sourceWarp",time:0.48,value:0,ramp:false)
            // A prior-format project has neither optional visual field.
            let legacy=AutomationProject(name:"Legacy",audioPath:audioURL.path,duration:0.6,baseline:["mode":8])
            let legacyDecoded=try JSONDecoder().decode(AutomationProject.self,from:JSONEncoder().encode(legacy))
            guard legacyDecoded.validated()?.frame(at:0.1).params.sourceMode==0 else {
                throw VisualMediaError.invalid("Legacy project decoding changed")
            }
            // Newest overlapping camera take is chosen; the original remains on disk.
            var overlap=project
            overlap.cameraTakes=(overlap.cameraTakes ?? [])+[CameraTake(path:"/tmp/second-take.mov",start:0.18,duration:0.06)]
            guard overlap.frame(at:0.20).visualSample?.url.lastPathComponent=="second-take.mov" else {
                throw VisualMediaError.invalid("Camera retake ordering incorrect")
            }
            let encoded=try JSONEncoder().encode(project)
            guard let reopened=try JSONDecoder().decode(AutomationProject.self,from:encoded).validated(),
                  reopened.frame(at:0.05).visualSample?.url==output,
                  reopened.frame(at:0.20).visualSample?.url.path==take.path,
                  reopened.frame(at:0.40).params.sourceMode==5,
                  reopened.frame(at:0.50).params.sourceMode==4,
                  reopened.frame(at:0.31).visualSample==nil else {
                throw VisualMediaError.invalid("Visual source timeline or project persistence failed")
            }
            let visualOutput=folder.appendingPathComponent("visual-smoke.mp4")
            finished=false;failure=nil
            VideoExporter.render(device:device,pipelines:pipelines,settings:params,liquidSettings:LiquidSettings(),
                                 geometry:GeometrySettings(),postFX:PostFXSettings(),capture:nil,microphone:false,
                                 width:128,height:128,fps:20,duration:0.6,url:visualOutput,audioURL:audioURL,
                                 fadeSeconds:0,fadeColor:.black,project:reopened,encoding:avc,
                                 progress:{_ in},completion:{error in failure=error;finished=true})
            let visualDeadline=Date().addingTimeInterval(180)
            while !finished && Date()<visualDeadline {_=RunLoop.current.run(mode:.default,before:Date().addingTimeInterval(0.05))}
            if !finished {VideoExporter.cancel();throw VisualMediaError.invalid("Visual-source export smoke test timed out")}
            if let failure=failure {throw VisualMediaError.invalid(failure)}
            let visualResult=AVURLAsset(url:visualOutput)
            guard visualResult.tracks(withMediaType:.video).count==1,visualResult.tracks(withMediaType:.audio).count==1,
                  abs(CMTimeGetSeconds(visualResult.duration)-0.6)<0.11 else {
                throw VisualMediaError.invalid("Visual-source export did not preserve the soundtrack or duration")
            }
            print("PASS: Linked movie, raw camera take, persisted visual timeline, shader overlay and music-synced export")
            return 0
        } catch {
            fputs("SELF-TEST FAILED: \(error.localizedDescription)\n",stderr)
            return 1
        }
    }
}
