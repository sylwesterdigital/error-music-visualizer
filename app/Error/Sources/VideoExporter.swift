import AppKit
import Foundation
import Metal
import AVFoundation
import CoreVideo
import CoreMedia
import AudioToolbox

// Native video encoder. No external multimedia executable or bundled codec.
final class VideoExporter {
    private static let cancellationLock=NSLock()
    private static var cancellationRequested=false
    static func cancel() {cancellationLock.lock();cancellationRequested=true;cancellationLock.unlock()}
    private static func resetCancellation() {cancellationLock.lock();cancellationRequested=false;cancellationLock.unlock()}
    private static func isCancelled()->Bool {cancellationLock.lock();defer {cancellationLock.unlock()};return cancellationRequested}
    private struct ExportFailure:LocalizedError {
        let message:String
        var errorDescription:String? {message}
    }
    private static func checkCancellation() throws {if isCancelled(){throw ExportFailure(message:"Export cancelled")}}
    private static func waitForInput(_ input:AVAssetWriterInput,writer:AVAssetWriter) throws {
        let deadline=ProcessInfo.processInfo.systemUptime+120
        while !input.isReadyForMoreMediaData {
            try checkCancellation()
            guard writer.status == .writing else {throw ExportFailure(message:writer.error?.localizedDescription ?? "Video encoder stopped")}
            guard ProcessInfo.processInfo.systemUptime<deadline else {throw ExportFailure(message:"Video encoder did not accept frames. Try a smaller resolution or frame rate.")}
            Thread.sleep(forTimeInterval:0.004)
        }
        try checkCancellation()
    }
    private static func finalize(_ writer:AVAssetWriter) throws {
        let done=DispatchSemaphore(value:0)
        writer.finishWriting {done.signal()}
        let deadline=ProcessInfo.processInfo.systemUptime+180
        while done.wait(timeout:.now()+0.1) == .timedOut {
            if isCancelled() {writer.cancelWriting();throw ExportFailure(message:"Export cancelled")}
            guard ProcessInfo.processInfo.systemUptime<deadline else {writer.cancelWriting();throw ExportFailure(message:"Video writer finalization timed out")}
        }
        try checkCancellation()
        guard writer.status == .completed else {throw ExportFailure(message:writer.error?.localizedDescription ?? "Video writer did not finish")}
    }
    private static func exportAsset(_ session:AVAssetExportSession,to url:URL,type:AVFileType,range:CMTimeRange?=nil,progress:((Double)->Void)?=nil) throws {
        guard session.supportedFileTypes.contains(type) else {throw ExportFailure(message:"The selected media cannot be exported to \(type.rawValue)")}
        session.outputURL=url;session.outputFileType=type
        session.shouldOptimizeForNetworkUse=true
        if let range=range {session.timeRange=range}
        let done=DispatchSemaphore(value:0)
        session.exportAsynchronously {done.signal()}
        var lastProgress=0.0
        while done.wait(timeout:.now()+0.1) == .timedOut {
            if isCancelled() {session.cancelExport();throw ExportFailure(message:"Export cancelled")}
            let value=Double(session.progress)
            if value.isFinite {
                lastProgress=min(1,max(lastProgress,value))
                progress?(lastProgress)
            }
        }
        try checkCancellation()
        guard session.status == .completed else {throw ExportFailure(message:session.error?.localizedDescription ?? "AVFoundation media export failed")}
        progress?(1)
    }
    private static func mergeAudio(videoURL:URL,audioURL:URL,finalURL:URL,scratch:URL,fileType:AVFileType,progress:@escaping(Double)->Void) throws {
        try checkCancellation()
        let video=AVURLAsset(url:videoURL)
        let audio=AVURLAsset(url:audioURL)
        guard let videoTrack=video.tracks(withMediaType:.video).first else {throw ExportFailure(message:"Rendered video has no video track")}
        guard let sourceAudio=audio.tracks(withMediaType:.audio).first else {throw ExportFailure(message:"The selected file has no readable audio track")}
        let duration=videoTrack.timeRange.duration
        let available=sourceAudio.timeRange.duration
        let audioLength=CMTimeMinimum(duration,available)
        guard audioLength.isNumeric,CMTimeCompare(audioLength,.zero)>0 else {throw ExportFailure(message:"Audio file is empty")}
        // Convert only audio to AAC, then mux both compatible compressed streams.
        // Passthrough preserves the resolution, FPS and quality of the video.
        let aacURL=scratch.appendingPathComponent("soundtrack.m4a")
        let audioOnly=AVMutableComposition()
        guard let target=audioOnly.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else {throw ExportFailure(message:"Cannot prepare soundtrack")}
        try target.insertTimeRange(CMTimeRange(start:sourceAudio.timeRange.start,duration:audioLength),of:sourceAudio,at:.zero)
        guard let encode=AVAssetExportSession(asset:audioOnly,presetName:AVAssetExportPresetAppleM4A) else {throw ExportFailure(message:"Cannot create AAC encoder")}
        try exportAsset(encode,to:aacURL,type:.m4a,progress:{progress(0.92+0.04*$0)})
        let aac=AVURLAsset(url:aacURL)
        guard let aacTrack=aac.tracks(withMediaType:.audio).first else {throw ExportFailure(message:"AAC encoder produced no audio")}
        let composition=AVMutableComposition()
        guard let v=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid),
              let a=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else {
            throw ExportFailure(message:"Cannot create final movie tracks")
        }
        try v.insertTimeRange(videoTrack.timeRange,of:videoTrack,at:.zero)
        v.preferredTransform=videoTrack.preferredTransform
        let length=CMTimeMinimum(duration,aacTrack.timeRange.duration)
        try a.insertTimeRange(CMTimeRange(start:aacTrack.timeRange.start,duration:length),of:aacTrack,at:.zero)
        guard let mux=AVAssetExportSession(asset:composition,presetName:AVAssetExportPresetPassthrough) else {throw ExportFailure(message:"Cannot mux video and soundtrack")}
        try exportAsset(mux,to:finalURL,type:fileType,range:CMTimeRange(start:.zero,duration:duration),progress:{progress(0.96+0.03*$0)})
    }

    static func render(device:MTLDevice,pipelines:FramePipelines,settings:Params,
                       liquidSettings:LiquidSettings,geometry:GeometrySettings,postFX:PostFXSettings,
                       capture:CaptureSource?,microphone:Bool,width:Int,height:Int,fps:Int,
                       duration:Double,url:URL,audioURL:URL?,fadeSeconds:Float,fadeColor:NSColor,
                       project:AutomationProject?=nil,visualFile:URL?=nil,visualFileLoop:Bool=true,encoding:ExportEncoding=ExportEncoding(),progress:@escaping(Double)->Void,
                       completion:@escaping(String?)->Void) {
        resetCancellation()
        // NSColor is read on the main thread before the worker starts.
        let rgb=fadeColor.usingColorSpace(.deviceRGB) ?? NSColor.black
        let fade=SIMD3<Float>(Float(rgb.redComponent),Float(rgb.greenComponent),Float(rgb.blueComponent))
        DispatchQueue.global(qos:.userInitiated).async {
            var failure:String?
            let scratch=url.deletingLastPathComponent().appendingPathComponent(".error-export-"+UUID().uuidString,isDirectory:true)
            defer {
                try? FileManager.default.removeItem(at:scratch)
                let result=failure
                DispatchQueue.main.async {completion(result)}
            }
            do {
                try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:true)
                let fileType=encoding.codec.fileType
                let ext=encoding.codec.fileExtension
                let intermediate=scratch.appendingPathComponent("video."+ext)
                let finalURL=scratch.appendingPathComponent("result."+ext)
                let microphoneURL=scratch.appendingPathComponent("microphone.caf")
                guard let queue=device.makeCommandQueue() else {throw ExportFailure(message:"Metal command queue unavailable")}
                let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
                desc.storageMode = .shared;desc.usage = [.renderTarget]
                guard let texture=device.makeTexture(descriptor:desc) else {throw ExportFailure(message:"Cannot allocate export texture")}
                let frames=FrameRenderer(device:device,pipelines:pipelines)
                let liveCapture=project==nil && ((settings.sourceMode>0.5 && visualFile==nil && capture != nil) || microphone)
                let movieReader=VisualMovieReader(device:device)
                let writer=try AVAssetWriter(outputURL:intermediate,fileType:fileType)
                writer.shouldOptimizeForNetworkUse=true
                let options=encoding.videoSettings(width:width,height:height,fps:fps)
                let resolvedCodec=encoding.codec.resolved(width:width,height:height)
                guard writer.canApply(outputSettings:options,forMediaType:.video) else {
                    throw ExportFailure(message:"This Mac cannot encode \(resolvedCodec.title) at \(width)×\(height), \(fps) fps with the chosen quality. Choose another codec, resolution, bitrate or frame rate.")
                }
                let videoInput=AVAssetWriterInput(mediaType:.video,outputSettings:options)
                videoInput.expectsMediaDataInRealTime=liveCapture
                let attributes:[String:Any]=[
                    kCVPixelBufferPixelFormatTypeKey as String:Int(kCVPixelFormatType_32BGRA),
                    kCVPixelBufferWidthKey as String:width,kCVPixelBufferHeightKey as String:height,
                    kCVPixelBufferIOSurfacePropertiesKey as String:[String:Any]()
                ]
                let adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:videoInput,sourcePixelBufferAttributes:attributes)
                guard writer.canAdd(videoInput) else {throw ExportFailure(message:"Cannot configure video encoder")}
                writer.add(videoInput)
                guard writer.startWriting() else {throw ExportFailure(message:writer.error?.localizedDescription ?? "Cannot start \(resolvedCodec.title) encoder with these settings")}
                writer.startSession(atSourceTime:.zero)
                defer {if writer.status == .writing {writer.cancelWriting()}}
                guard let pool=adaptor.pixelBufferPool else {throw ExportFailure(message:"Encoder pixel buffer pool unavailable")}
                let total=max(1,Int((duration*Double(fps)).rounded()))
                let liquidSimulation=LiquidSimulation()
                let analysis=microphone ? nil : audioURL.flatMap{AudioAnalysis(url:$0)}
                // A custom export duration can extend beyond the linked
                // soundtrack. The remaining video is silent and audio reactivity
                // becomes zero rather than holding the final spectrum forever.
                let audioLength:Double?=audioURL.flatMap{url in
                    let asset=AVURLAsset(url:url)
                    guard let track=asset.tracks(withMediaType:.audio).first else {return nil}
                    let length=CMTimeGetSeconds(track.timeRange.duration)
                    return length.isFinite && length>0 ? length : nil
                }
                var micRecording=false
                if microphone {
                    guard let capture=capture else {throw ExportFailure(message:"Microphone unavailable")}
                    capture.beginRecording(to:microphoneURL,duration:duration);micRecording=true
                }
                defer {if micRecording {_=capture?.endRecording()}}
                let liveStart=ProcessInfo.processInfo.systemUptime
                var previous:CVPixelBuffer?
                for frame in 0..<total {
                    try autoreleasepool {
                        try checkCancellation()
                        let targetTime=Double(frame)/Double(fps)
                        if liveCapture {
                            let wait=liveStart+targetTime-ProcessInfo.processInfo.systemUptime
                            if wait>0 {Thread.sleep(forTimeInterval:wait)}
                        }
                        try waitForInput(videoInput,writer:writer)
                        let late=liveCapture && previous != nil && ProcessInfo.processInfo.systemUptime-liveStart-targetTime>1.5/Double(fps)
                        if !late {
                            guard let command=queue.makeCommandBuffer() else {throw ExportFailure(message:"Cannot create Metal render command")}
                            let automation=project?.frame(at:targetTime)
                            var params=automation?.params ?? settings
                            params.time=Float(targetTime)
                            if microphone,let capture=capture {
                                let a=capture.bands();params.audioVolume=a.0;params.audioBass=a.1;params.audioMid=a.2;params.audioTreble=a.3
                            } else if let analysis=analysis {
                                let a:(Float,Float,Float,Float)=targetTime >= (audioLength ?? .infinity) ? (0,0,0,0) : analysis.at(targetTime)
                                params.audioVolume=a.0;params.audioBass=a.1;params.audioMid=a.2;params.audioTreble=a.3
                            }
                            params.aspect=Float(width)/Float(height)
                            if automation==nil {params.mouseActive=0;params.mouseDown=0}
                            params.fadeSeconds=fadeSeconds;params.fadeRed=fade.x;params.fadeGreen=fade.y;params.fadeBlue=fade.z
                            var liquid=automation?.liquid ?? liquidSettings
                            liquid.count=liquid.enabled>0.5 ? Float(min(32,max(1,Int(liquid.density*32)))) : 0
                            liquidSimulation.advance(to:targetTime,settings:liquid)
                            let packed=liquidSimulation.state.drops+liquidSimulation.state.trails
                            var camera:CameraFrame?
                            if params.sourceMode>0.5 {
                                if let automation=automation {
                                    if let sample=automation.visualSample {
                                        camera=try movieReader.frame(sample)
                                    } else if automation.visualKind==1 {
                                        throw ExportFailure(message:"Link the project's video file before exporting.")
                                    } else {
                                        // Unrecorded camera intervals are procedural. Never
                                        // substitute today's live camera for a saved camera take.
                                        params.sourceMode=0
                                    }
                                } else if let video=visualFile {
                                    camera=try movieReader.frame(VisualSample(url:video,time:targetTime,loop:visualFileLoop))
                                } else if let capture=capture {
                                    camera=capture.frame()
                                    if camera==nil {throw ExportFailure(message:"Camera frame unavailable")}
                                } else {params.sourceMode=0}
                            }
                            guard frames.encode(command,output:texture,params:params,liquid:liquid,packed:packed,
                                                geometry:automation?.geometry ?? geometry,camera:camera,postFX:automation?.fx ?? postFX) else {
                                throw ExportFailure(message:"Cannot encode Metal render passes")
                            }
                            command.commit();command.waitUntilCompleted()
                            guard command.status == .completed else {throw ExportFailure(message:command.error?.localizedDescription ?? "GPU rendering failed")}
                            var buffer:CVPixelBuffer?
                            let rc=CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault,pool,&buffer)
                            guard rc==kCVReturnSuccess,let pixel=buffer else {throw ExportFailure(message:"Cannot allocate video frame")}
                            guard CVPixelBufferLockBaseAddress(pixel,[])==kCVReturnSuccess else {throw ExportFailure(message:"Cannot lock video frame")}
                            do {
                                defer {CVPixelBufferUnlockBaseAddress(pixel,[])}
                                guard let base=CVPixelBufferGetBaseAddress(pixel) else {throw ExportFailure(message:"Video frame has no pixel storage")}
                                texture.getBytes(base,bytesPerRow:CVPixelBufferGetBytesPerRow(pixel),
                                                 from:MTLRegionMake2D(0,0,width,height),mipmapLevel:0)
                            }
                            previous=pixel
                        }
                        guard let pixel=previous,adaptor.append(pixel,withPresentationTime:CMTime(value:Int64(frame),timescale:Int32(fps))) else {
                            throw ExportFailure(message:writer.error?.localizedDescription ?? "Video encoder rejected a frame")
                        }
                    }
                    if frame%max(1,fps/2)==0 || frame==total-1 {
                        let value=0.9*Double(frame+1)/Double(total)
                        DispatchQueue.main.async {progress(value)}
                    }
                }
                if micRecording {
                    while ProcessInfo.processInfo.systemUptime<liveStart+duration {try checkCancellation();Thread.sleep(forTimeInterval:0.02)}
                    let error=capture?.endRecording();micRecording=false
                    if let error=error {throw ExportFailure(message:error)}
                }
                writer.endSession(atSourceTime:CMTime(value:Int64(total),timescale:Int32(fps)))
                videoInput.markAsFinished()
                try finalize(writer)
                DispatchQueue.main.async {progress(0.92)}
                if let soundtrack=microphone ? microphoneURL : audioURL {
                    try mergeAudio(videoURL:intermediate,audioURL:soundtrack,finalURL:finalURL,scratch:scratch,fileType:fileType,progress:{value in
                        DispatchQueue.main.async {progress(value)}
                    })
                } else {try FileManager.default.moveItem(at:intermediate,to:finalURL)}
                DispatchQueue.main.async {progress(0.99)}
                try checkCancellation()
                if FileManager.default.fileExists(atPath:url.path) {
                    _=try FileManager.default.replaceItemAt(url,withItemAt:finalURL)
                } else {try FileManager.default.moveItem(at:finalURL,to:url)}
                DispatchQueue.main.async {progress(1)}
            } catch {failure=error.localizedDescription}
        }
    }
}
