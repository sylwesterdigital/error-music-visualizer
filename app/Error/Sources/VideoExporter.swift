import AppKit
import Foundation
import Metal
import AVFoundation
import CoreVideo
import CoreMedia
import AudioToolbox
import Darwin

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
    private static func requireFreeSpace(_ directory:URL) throws {
        if let free=ExportStorageEstimate.available(at:directory),free<ExportStorageEstimate.minimumFree {
            throw ExportFailure(message:"Disk full: export stopped before exhausting the destination volume.")
        }
    }
    private static func storageFailure(_ error:Error,at directory:URL,estimate:ExportStorageEstimate)->String {
        var current:NSError?=error as NSError
        var diskFull=false
        for _ in 0..<6 {
            guard let e=current else {break}
            let message=e.localizedDescription.lowercased()
            if (e.domain==NSPOSIXErrorDomain && e.code==Int(ENOSPC)) ||
                (e.domain==NSCocoaErrorDomain && e.code==CocoaError.Code.fileWriteOutOfSpace.rawValue) ||
                (e.domain==AVFoundationErrorDomain && e.code==AVError.Code.diskFull.rawValue) ||
                message.contains("disk full") || message.contains("disk is full") ||
                message.contains("no space left") || message.contains("out of space") ||
                message.contains("not enough space") || message.contains("insufficient disk space") {
                diskFull=true;break
            }
            current=e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        guard diskFull else {return error.localizedDescription}
        let free=ExportStorageEstimate.available(at:directory).map{ExportStorageEstimate.describe($0)} ?? "Unknown"
        return "Not enough space on the export destination.\nAvailable at failure: " + free +
            "\nEstimated output: " + ExportStorageEstimate.describe(estimate.finalBytes) +
            "\nRecommended working space: " + ExportStorageEstimate.describe(estimate.workingBytes) +
            "\n\nChoose HEVC, a lower bitrate, or another destination drive. Partial export files are discarded."
    }
    private static func waitForInput(_ input:AVAssetWriterInput,writer:AVAssetWriter,checkAudio:() throws -> Void={}) throws {
        let deadline=ProcessInfo.processInfo.systemUptime+120
        while !input.isReadyForMoreMediaData {
            try checkCancellation()
            try checkAudio()
            guard writer.status == .writing else {throw writer.error ?? ExportFailure(message:"Video encoder stopped")}
            guard ProcessInfo.processInfo.systemUptime<deadline else {throw ExportFailure(message:"Video encoder did not accept frames. Try a smaller resolution or frame rate.")}
            Thread.sleep(forTimeInterval:0.004)
        }
        try checkCancellation()
        try checkAudio()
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
        guard writer.status == .completed else {throw writer.error ?? ExportFailure(message:"Video writer did not finish")}
    }
    private static func exportAsset(_ session:AVAssetExportSession,to url:URL,type:AVFileType,range:CMTimeRange?=nil,progress:((Double)->Void)?=nil) throws {
        guard session.supportedFileTypes.contains(type) else {throw ExportFailure(message:"The selected media cannot be exported to \(type.rawValue)")}
        session.outputURL=url;session.outputFileType=type
        session.shouldOptimizeForNetworkUse=false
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
        guard session.status == .completed else {throw session.error ?? ExportFailure(message:"AVFoundation media export failed")}
        progress?(1)
    }
    private static func prepareAAC(audioURL:URL,duration:CMTime,aacURL:URL,progress:((Double)->Void)?=nil) throws {
        try checkCancellation()
        let audio=AVURLAsset(url:audioURL)
        guard let sourceAudio=audio.tracks(withMediaType:.audio).first else {throw ExportFailure(message:"The selected file has no readable audio track")}
        let audioLength=CMTimeMinimum(duration,sourceAudio.timeRange.duration)
        guard audioLength.isNumeric,CMTimeCompare(audioLength,.zero)>0 else {throw ExportFailure(message:"Audio file is empty")}
        // A small AAC file normalizes the audio timeline to zero, trims to the
        // export duration and preserves the existing native AAC encoder.
        let audioOnly=AVMutableComposition()
        guard let target=audioOnly.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else {throw ExportFailure(message:"Cannot prepare soundtrack")}
        try target.insertTimeRange(CMTimeRange(start:sourceAudio.timeRange.start,duration:audioLength),of:sourceAudio,at:.zero)
        guard let encode=AVAssetExportSession(asset:audioOnly,presetName:AVAssetExportPresetAppleM4A) else {throw ExportFailure(message:"Cannot create AAC encoder")}
        try exportAsset(encode,to:aacURL,type:.m4a,progress:progress)
    }

    // Staged AAC is passed through, not re-encoded. Audio and video inputs
    // independently honor writer backpressure so neither can starve the other.
    private final class SoundtrackWriter {
        private let reader:AVAssetReader
        private let output:AVAssetReaderTrackOutput
        let input:AVAssetWriterInput
        private let group=DispatchGroup()
        private let lock=NSLock()
        private var stopped=false
        private var failure:Error?
        init(url:URL,writer:AVAssetWriter) throws {
            let asset=AVURLAsset(url:url)
            guard let track=asset.tracks(withMediaType:.audio).first,
                  let sourceFormat=track.formatDescriptions.first else {throw ExportFailure(message:"AAC staging produced no audio")}
            // AVAssetTrack.formatDescriptions is an array of CMFormatDescription.
            let hint=sourceFormat as! CMFormatDescription
            let aacReader=try AVAssetReader(asset:asset)
            let aacOutput=AVAssetReaderTrackOutput(track:track,outputSettings:nil)
            aacOutput.alwaysCopiesSampleData=false
            guard aacReader.canAdd(aacOutput) else {throw ExportFailure(message:"Cannot read staged AAC samples")}
            aacReader.add(aacOutput)
            let aacInput=AVAssetWriterInput(mediaType:.audio,outputSettings:nil,sourceFormatHint:hint)
            aacInput.expectsMediaDataInRealTime=false
            guard writer.canAdd(aacInput) else {throw ExportFailure(message:"Cannot attach soundtrack to the output container")}
            writer.add(aacInput)
            reader=aacReader;output=aacOutput;input=aacInput
        }
        private func shouldStop()->Bool {lock.lock();defer {lock.unlock()};return stopped}
        func checkFailure() throws {
            lock.lock();let error=failure;lock.unlock()
            if let error=error {throw error}
        }
        func start(writer:AVAssetWriter) throws {
            guard reader.startReading() else {throw reader.error ?? ExportFailure(message:"Cannot start soundtrack reader")}
            group.enter()
            DispatchQueue.global(qos:.userInitiated).async {
                defer {
                    if self.reader.status == .reading {self.reader.cancelReading()}
                    self.group.leave()
                }
                do {
                    while !self.shouldStop() {
                        try VideoExporter.checkCancellation()
                        guard writer.status == .writing else {throw writer.error ?? ExportFailure(message:"Movie writer stopped")}
                        if !self.input.isReadyForMoreMediaData {
                            Thread.sleep(forTimeInterval:0.004);continue
                        }
                        let appended=try autoreleasepool { () throws->Bool in
                            guard let sample=self.output.copyNextSampleBuffer() else {return false}
                            guard self.input.append(sample) else {throw writer.error ?? ExportFailure(message:"Movie writer rejected an AAC sample")}
                            return true
                        }
                        if !appended {
                            guard self.reader.status == .completed else {throw self.reader.error ?? ExportFailure(message:"Soundtrack reader stopped unexpectedly")}
                            self.input.markAsFinished()
                            return
                        }
                    }
                } catch {
                    self.lock.lock();self.failure=error;self.lock.unlock()
                    if writer.status == .writing {self.input.markAsFinished()}
                }
            }
        }
        func finish() throws {
            let deadline=ProcessInfo.processInfo.systemUptime+180
            while group.wait(timeout:.now()+0.1) == .timedOut {
                try VideoExporter.checkCancellation();try checkFailure()
                guard ProcessInfo.processInfo.systemUptime<deadline else {throw ExportFailure(message:"Soundtrack writing timed out")}
            }
            try checkFailure()
        }
        func stopAndWait() {
            lock.lock();stopped=true;lock.unlock()
            group.wait()
        }
    }

    // The live microphone arrives in wall-clock time. It retains the existing
    // post-capture mux path; linked music does not take this path.
    private static func mergeAudio(videoURL:URL,audioURL:URL,finalURL:URL,scratch:URL,fileType:AVFileType,progress:@escaping(Double)->Void) throws {
        try checkCancellation()
        let video=AVURLAsset(url:videoURL)
        guard let videoTrack=video.tracks(withMediaType:.video).first else {throw ExportFailure(message:"Rendered video has no video track")}
        let duration=videoTrack.timeRange.duration
        let aacURL=scratch.appendingPathComponent("soundtrack.m4a")
        try prepareAAC(audioURL:audioURL,duration:duration,aacURL:aacURL,progress:{progress(0.92+0.04*$0)})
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
                try requireFreeSpace(url.deletingLastPathComponent())
                try FileManager.default.createDirectory(at:scratch,withIntermediateDirectories:true)
                let fileType=encoding.codec.fileType
                let ext=encoding.codec.fileExtension
                let finalURL=scratch.appendingPathComponent("result."+ext)
                // Ordinary file-audio exports write directly to the one staged
                // final movie. Only a live microphone needs a second movie.
                let intermediate=microphone ? scratch.appendingPathComponent("video."+ext) : finalURL
                let aacURL=scratch.appendingPathComponent("soundtrack.m4a")
                let total=max(1,Int((duration*Double(fps)).rounded()))
                let endTime=CMTime(value:Int64(total),timescale:Int32(fps))
                if !microphone,let soundtrack=audioURL {
                    try prepareAAC(audioURL:soundtrack,duration:endTime,aacURL:aacURL,progress:{value in
                        DispatchQueue.main.async {progress(0.02*value)}
                    })
                }
                try requireFreeSpace(scratch)
                let microphoneURL=scratch.appendingPathComponent("microphone.caf")
                guard let queue=device.makeCommandQueue() else {throw ExportFailure(message:"Metal command queue unavailable")}
                let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:width,height:height,mipmapped:false)
                desc.storageMode = .shared;desc.usage = [.renderTarget]
                guard let texture=device.makeTexture(descriptor:desc) else {throw ExportFailure(message:"Cannot allocate export texture")}
                let frames=FrameRenderer(device:device,pipelines:pipelines)
                let liveCapture=project==nil && ((settings.sourceMode>0.5 && visualFile==nil && capture != nil) || microphone)
                let movieReader=VisualMovieReader(device:device)
                let writer=try AVAssetWriter(outputURL:intermediate,fileType:fileType)
                writer.shouldOptimizeForNetworkUse=false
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
                let soundtrack:SoundtrackWriter?
                if !microphone && audioURL != nil {soundtrack=try SoundtrackWriter(url:aacURL,writer:writer)}
                else {soundtrack=nil}
                guard writer.startWriting() else {throw writer.error ?? ExportFailure(message:"Cannot start \(resolvedCodec.title) encoder with these settings")}
                writer.startSession(atSourceTime:.zero)
                defer {if writer.status == .writing {writer.cancelWriting()}}
                defer {soundtrack?.stopAndWait()}
                try soundtrack?.start(writer:writer)
                guard let pool=adaptor.pixelBufferPool else {throw ExportFailure(message:"Encoder pixel buffer pool unavailable")}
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
                var lastSpaceCheck=ProcessInfo.processInfo.systemUptime
                for frame in 0..<total {
                    try autoreleasepool {
                        try checkCancellation()
                        try soundtrack?.checkFailure()
                        let now=ProcessInfo.processInfo.systemUptime
                        if now-lastSpaceCheck>=1 {
                            try requireFreeSpace(scratch);lastSpaceCheck=now
                        }
                        let targetTime=Double(frame)/Double(fps)
                        if liveCapture {
                            let wait=liveStart+targetTime-ProcessInfo.processInfo.systemUptime
                            if wait>0 {Thread.sleep(forTimeInterval:wait)}
                        }
                        try waitForInput(videoInput,writer:writer,checkAudio:{
                            try soundtrack?.checkFailure()
                            let checkTime=ProcessInfo.processInfo.systemUptime
                            if checkTime-lastSpaceCheck>=1 {
                                try requireFreeSpace(scratch);lastSpaceCheck=checkTime
                            }
                        })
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
                            throw writer.error ?? ExportFailure(message:"Video encoder rejected a frame")
                        }
                    }
                    if frame%max(1,fps/2)==0 || frame==total-1 {
                        let start:Double=soundtrack == nil ? 0 : 0.02
                        let value=frame==total-1 ? 0.9 : start+(0.9-start)*Double(frame+1)/Double(total)
                        DispatchQueue.main.async {progress(value)}
                    }
                }
                if micRecording {
                    while ProcessInfo.processInfo.systemUptime<liveStart+duration {try checkCancellation();Thread.sleep(forTimeInterval:0.02)}
                    let error=capture?.endRecording();micRecording=false
                    if let error=error {throw ExportFailure(message:error)}
                }
                // Mark video finished before waiting for the audio input so
                // audio can drain past the last video frame without backpressure.
                videoInput.markAsFinished()
                try soundtrack?.finish()
                writer.endSession(atSourceTime:endTime)
                try requireFreeSpace(scratch)
                try finalize(writer)
                DispatchQueue.main.async {progress(0.92)}
                if microphone {
                    try mergeAudio(videoURL:intermediate,audioURL:microphoneURL,finalURL:finalURL,scratch:scratch,fileType:fileType,progress:{value in
                        DispatchQueue.main.async {progress(value)}
                    })
                }
                DispatchQueue.main.async {progress(0.99)}
                try checkCancellation()
                if FileManager.default.fileExists(atPath:url.path) {
                    _=try FileManager.default.replaceItemAt(url,withItemAt:finalURL)
                } else {try FileManager.default.moveItem(at:finalURL,to:url)}
                DispatchQueue.main.async {progress(1)}
            } catch {
                let request=ExportRequest(width:width,height:height,fps:fps,duration:duration,matchSource:false,encoding:encoding)
                let estimate=ExportStorageEstimate(request:request,hasAudio:audioURL != nil || microphone,liveMicrophone:microphone)
                failure=storageFailure(error,at:url.deletingLastPathComponent(),estimate:estimate)
            }
        }
    }
}
