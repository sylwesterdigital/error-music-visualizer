import Foundation
import AVFoundation
import CoreMedia
import CoreVideo
import Metal

// Video is visual-only. The project's linked music remains its sole audio clock.
struct CameraTake: Codable {
    var id: UUID = UUID()
    var path: String
    var start: Double
    var duration: Double
    var end: Double {start+duration}
    func contains(_ t:Double)->Bool {t>=start && t<end}
}
struct VisualSample {
    let url:URL
    let time:Double
    let loop:Bool
}
enum VisualMediaError:LocalizedError {
    case invalid(String)
    var errorDescription:String? {
        switch self {case .invalid(let text): return text}
    }
}

// The reader is owned by exactly one renderer/worker. It uses presentation
// timestamps (not render iteration counts), preserves orientation, and seeks
// on backward jumps or large forward jumps, without preloading the movie.
final class VisualMovieReader {
    private let device:MTLDevice
    private var cache:CVMetalTextureCache?
    private var url:URL?
    private var asset:AVURLAsset?
    private var track:AVAssetTrack?
    private var reader:AVAssetReader?
    private var output:AVAssetReaderOutput?
    private var next:CMSampleBuffer?
    private var held:CameraFrame?
    private var requested:Double = -1
    private var eof=false
    private var length:Double=0
    private var nominal:Double=30
    private var origin:CMTime = .zero
    init(device:MTLDevice) {
        self.device=device
        CVMetalTextureCacheCreate(kCFAllocatorDefault,nil,device,nil,&cache)
    }
    static func duration(of url:URL)->Double? {
        let asset=AVURLAsset(url:url)
        guard asset.isReadable, let track=asset.tracks(withMediaType:.video).first else {return nil}
        let d=CMTimeGetSeconds(track.timeRange.duration)
        let size=track.naturalSize
        return d.isFinite && d>0 && size.width>0 && size.height>0 ? d : nil
    }
    private func resetStream() {
        reader?.cancelReading();reader=nil;output=nil;next=nil;held=nil;requested = -1;eof=false
    }
    private func open(_ source:URL) throws {
        resetStream()
        if let cache=cache {CVMetalTextureCacheFlush(cache,0)}
        url=nil;asset=nil;track=nil
        let item=AVURLAsset(url:source)
        guard item.isReadable,let video=item.tracks(withMediaType:.video).first else {
            throw VisualMediaError.invalid("Cannot read video: "+source.lastPathComponent)
        }
        let d=CMTimeGetSeconds(video.timeRange.duration)
        guard d.isFinite,d>0 else {throw VisualMediaError.invalid("Video has no usable duration: "+source.lastPathComponent)}
        length=d;origin=video.timeRange.start
        let f=Double(video.nominalFrameRate);nominal=f.isFinite && f>0 ? min(120,max(1,f)) : 30
        url=source;asset=item;track=video
    }
    private func seekReader(_ t:Double) throws {
        resetStream()
        guard let asset=asset,let track=track else {throw VisualMediaError.invalid("No visual media selected")}
        let r=try AVAssetReader(asset:asset)
        let settings:[String:Any]=[kCVPixelBufferPixelFormatTypeKey as String:Int(kCVPixelFormatType_32BGRA),
                                  kCVPixelBufferIOSurfacePropertiesKey as String:[String:Any]()]
        let transform=track.preferredTransform
        let result:AVAssetReaderOutput
        if transform.isIdentity {
            result=AVAssetReaderTrackOutput(track:track,outputSettings:settings)
        } else {
            // Video composition correctly applies the container orientation
            // (including rotated/portrait phone footage) before Metal sampling.
            let rect=CGRect(origin:.zero,size:track.naturalSize).applying(transform).standardized
            guard rect.width>=1,rect.height>=1 else {throw VisualMediaError.invalid("Invalid video orientation")}
            let comp=AVMutableVideoComposition()
            comp.renderSize=CGSize(width:ceil(rect.width),height:ceil(rect.height))
            comp.frameDuration=CMTime(value:1000,timescale:Int32((nominal*1000).rounded()))
            let instruction=AVMutableVideoCompositionInstruction()
            instruction.timeRange=track.timeRange
            let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:track)
            var corrected=transform
            corrected.tx -= rect.minX;corrected.ty -= rect.minY
            layer.setTransform(corrected,at:origin)
            instruction.layerInstructions=[layer];comp.instructions=[instruction]
            let composed=AVAssetReaderVideoCompositionOutput(videoTracks:[track],videoSettings:settings)
            composed.videoComposition=comp
            result=composed
        }
        result.alwaysCopiesSampleData=false
        guard r.canAdd(result) else {throw VisualMediaError.invalid("Cannot configure video decoder")}
        r.add(result)
        // Small lookback ensures a video frame preceding the exact seek time.
        let start=max(0,t-0.15)
        r.timeRange=CMTimeRange(start:CMTimeAdd(origin,CMTime(seconds:start,preferredTimescale:60000)),
                               duration:CMTime(seconds:length-start,preferredTimescale:60000))
        guard r.startReading() else {throw VisualMediaError.invalid(r.error?.localizedDescription ?? "Video decoder failed to start")}
        reader=r;output=result
    }
    private func texture(_ sample:CMSampleBuffer)->CameraFrame? {
        guard let pixel=CMSampleBufferGetImageBuffer(sample) else {return nil}
        let w=CVPixelBufferGetWidth(pixel),h=CVPixelBufferGetHeight(pixel)
        var cv:CVMetalTexture?
        if let cache=cache {
            CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault,cache,pixel,nil,.bgra8Unorm,w,h,0,&cv)
        }
        if let backing=cv,let value=CVMetalTextureGetTexture(backing) {
            return CameraFrame(texture:value,backing:backing,pixels:pixel)
        }
        let desc=MTLTextureDescriptor.texture2DDescriptor(pixelFormat:.bgra8Unorm,width:w,height:h,mipmapped:false)
        desc.storageMode = .shared;desc.usage = .shaderRead
        guard let value=device.makeTexture(descriptor:desc),
              CVPixelBufferLockBaseAddress(pixel,.readOnly)==kCVReturnSuccess else {return nil}
        defer {CVPixelBufferUnlockBaseAddress(pixel,.readOnly)}
        guard let bytes=CVPixelBufferGetBaseAddress(pixel) else {return nil}
        value.replace(region:MTLRegionMake2D(0,0,w,h),mipmapLevel:0,withBytes:bytes,bytesPerRow:CVPixelBufferGetBytesPerRow(pixel))
        return CameraFrame(texture:value,backing:nil,pixels:pixel)
    }
    func frame(_ sample:VisualSample)throws->CameraFrame {
        if url != sample.url {try open(sample.url)}
        let t0=max(0,sample.time)
        let target=sample.loop ? t0.truncatingRemainder(dividingBy:length) : min(t0,max(0,length-0.5/nominal))
        if reader==nil || target<requested-0.00001 || target-requested>0.75 {try seekReader(target)}
        requested=target
        while !eof {
            if next==nil {
                next=output?.copyNextSampleBuffer()
                if next==nil {eof=true;break}
            }
            guard let buffer=next else {break}
            let pts=CMTimeGetSeconds(CMTimeSubtract(CMSampleBufferGetPresentationTimeStamp(buffer),origin))
            if pts>target+0.0001 && held != nil {break}
            guard let value=texture(buffer) else {throw VisualMediaError.invalid("Cannot upload decoded video frame to Metal")}
            held=value;next=nil
            if pts>target+0.0001 {break}
        }
        if reader?.status == .failed {throw VisualMediaError.invalid(reader?.error?.localizedDescription ?? "Video decode failed")}
        guard let value=held else {throw VisualMediaError.invalid("No video frame at the selected time")}
        return value
    }
}

// Preview decoding is a latest-only worker. Slow or high-resolution movie
// decoding cannot queue hundreds of stale frames or block the UI/audio clock.
final class VisualMoviePreview {
    private let reader:VisualMovieReader
    private let queue=DispatchQueue(label:"error.video.preview",qos:.userInitiated)
    private let lock=NSLock()
    private var pending:VisualSample?
    private var decoding:VisualSample?
    private var readySample:VisualSample?
    private var readyFrame:CameraFrame?
    private var working=false
    private var generation:UInt64=0
    init(device:MTLDevice) {reader=VisualMovieReader(device:device)}
    var revision:UInt64 {
        lock.lock();defer {lock.unlock()};return generation
    }
    private func same(_ a:VisualSample?,_ b:VisualSample)->Bool {
        guard let a=a else {return false}
        return a.url==b.url && a.loop==b.loop && abs(a.time-b.time)<0.004
    }
    func frame(_ sample:VisualSample)->CameraFrame? {
        lock.lock()
        let matching=readySample.map{$0.url==sample.url && $0.loop==sample.loop && abs($0.time-sample.time)<0.25} ?? false
        let frame=matching ? readyFrame : nil
        if !same(readySample,sample) && !same(decoding,sample) && !same(pending,sample) {
            pending=sample
            if !working {
                working=true
                queue.async { [weak self] in self?.drain() }
            }
        }
        lock.unlock()
        return frame
    }
    private func drain() {
        while true {
            lock.lock()
            guard let request=pending else {working=false;decoding=nil;lock.unlock();return}
            pending=nil;decoding=request;lock.unlock()
            let frame=autoreleasepool {try? reader.frame(request)}
            lock.lock();readySample=request;readyFrame=frame;generation &+= 1;decoding=nil;lock.unlock()
        }
    }
}

// A raw camera take records only pixels, never microphone or shader output.
// The recorder supplies soundtrack playhead timestamps. A new writer is
// created at each resumed interval, so pause/seek/loop never distort timing.
final class CameraTakeWriter {
    let url:URL
    let start:Double
    private let writer:AVAssetWriter
    private let input:AVAssetWriterInput
    private let adaptor:AVAssetWriterInputPixelBufferAdaptor
    private let width:Int
    private let height:Int
    private var lastPTS:Double = -1
    private var finished=false
    var lastTime:Double {start+max(0,lastPTS)}
    init(folder:URL,start:Double,first:CameraFrame)throws {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let destination=folder.appendingPathComponent(UUID().uuidString+".mov")
        self.url=destination;self.start=start
        width=CVPixelBufferGetWidth(first.pixels);height=CVPixelBufferGetHeight(first.pixels)
        writer=try AVAssetWriter(outputURL:destination,fileType:.mov)
        let options:[String:Any]=[AVVideoCodecKey:AVVideoCodecType.h264,AVVideoWidthKey:width,AVVideoHeightKey:height,
                                  AVVideoCompressionPropertiesKey:[AVVideoAverageBitRateKey:8_000_000,
                                                                   AVVideoExpectedSourceFrameRateKey:30]]
        input=AVAssetWriterInput(mediaType:.video,outputSettings:options)
        input.expectsMediaDataInRealTime=true
        adaptor=AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:input,sourcePixelBufferAttributes:nil)
        guard writer.canAdd(input) else {throw VisualMediaError.invalid("Cannot configure camera take encoder")}
        writer.add(input)
        guard writer.startWriting() else {throw VisualMediaError.invalid(writer.error?.localizedDescription ?? "Cannot start camera take encoder")}
        writer.startSession(atSourceTime:.zero)
    }
    @discardableResult func append(_ frame:CameraFrame,at timelineTime:Double)throws->Bool {
        guard !finished,writer.status == .writing else {throw VisualMediaError.invalid(writer.error?.localizedDescription ?? "Camera take encoder stopped")}
        let t=max(0,timelineTime-start)
        // Limit camera take capture to approximately 30fps, retaining its
        // actual playhead times. Encoder congestion drops a frame, not time.
        guard lastPTS<0 || t-lastPTS>=1.0/30.0-0.003 else {return false}
        guard CVPixelBufferGetWidth(frame.pixels)==width,CVPixelBufferGetHeight(frame.pixels)==height else {
            throw VisualMediaError.invalid("Camera dimensions changed during recording")
        }
        guard input.isReadyForMoreMediaData else {return false}
        let stamp=lastPTS<0 ? 0 : t
        guard adaptor.append(frame.pixels,withPresentationTime:CMTime(seconds:stamp,preferredTimescale:60000)) else {
            throw VisualMediaError.invalid(writer.error?.localizedDescription ?? "Cannot encode camera frame")
        }
        lastPTS=stamp
        return true
    }
    func finish(at time:Double)throws->CameraTake? {
        guard !finished else {return nil}
        finished=true
        guard lastPTS>=0 else {writer.cancelWriting();try? FileManager.default.removeItem(at:url);return nil}
        // If the camera temporarily loses frames, hold its last captured image.
        let elapsed=max(lastPTS+1.0/30.0,time-start)
        writer.endSession(atSourceTime:CMTime(seconds:elapsed,preferredTimescale:60000))
        input.markAsFinished()
        let done=DispatchSemaphore(value:0)
        let finishingWriter=writer
        DispatchQueue.global(qos:.userInitiated).async {
            finishingWriter.finishWriting {done.signal()}
        }
        guard done.wait(timeout:.now()+20) == .success,writer.status == .completed else {
            writer.cancelWriting();try? FileManager.default.removeItem(at:url)
            throw VisualMediaError.invalid(writer.error?.localizedDescription ?? "Camera take could not finish")
        }
        return CameraTake(path:url.path,start:start,duration:elapsed)
    }
    func cancel() {
        guard !finished else {return};finished=true
        writer.cancelWriting();try? FileManager.default.removeItem(at:url)
    }
    deinit {cancel()}
}
