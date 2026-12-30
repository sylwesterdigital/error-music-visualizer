import AppKit
import AVFoundation
import Foundation

enum ExportCodec: String, CaseIterable {
    case automatic, h264, hevc, proRes422, proResHQ

    var title: String {
        switch self {
        case .automatic: return "Automatic · MP4"
        case .h264: return "H.264 / AVC · MP4"
        case .hevc: return "H.265 / HEVC · MP4"
        case .proRes422: return "Apple ProRes 422 · MOV"
        case .proResHQ: return "Apple ProRes 422 HQ · MOV"
        }
    }
    var isProRes: Bool { self == .proRes422 || self == .proResHQ }
    var fileType: AVFileType { isProRes ? .mov : .mp4 }
    var fileExtension: String { isProRes ? "mov" : "mp4" }
    func resolved(width: Int, height: Int) -> ExportCodec {
        self == .automatic ? (max(width,height)>4096 ? .hevc : .h264) : self
    }
    var avCodec: AVVideoCodecType {
        switch self {
        case .automatic, .h264: return .h264
        case .hevc: return .hevc
        case .proRes422: return .proRes422
        case .proResHQ: return .proRes422HQ
        }
    }
    var description: String {
        switch self {
        case .automatic: return "Selects H.264 or HEVC for the chosen resolution."
        case .h264: return "Broad compatibility with browsers, players and editors."
        case .hevc: return "More efficient compression. Requires HEVC-compatible playback."
        case .proRes422: return "High-quality editing format. Significantly larger files."
        case .proResHQ: return "Higher-bitrate editing format. Significantly larger files."
        }
    }
}

enum ExportQuality: String, CaseIterable {
    case compact, balanced, high, maximum, custom
    var title: String {
        switch self {
        case .compact: return "Compact"
        case .balanced: return "Balanced"
        case .high: return "High quality"
        case .maximum: return "Maximum quality"
        case .custom: return "Custom bitrate"
        }
    }
    var bitsPerPixel: Double {
        switch self {
        case .compact: return 0.06
        case .balanced, .custom: return 0.13
        case .high: return 0.23
        case .maximum: return 0.40
        }
    }
}

struct ExportEncoding {
    var codec: ExportCodec = .automatic
    var quality: ExportQuality = .balanced
    var customMbps: Double = 16

    func bitRate(width: Int,height: Int,fps: Int) -> Int? {
        let actual=codec.resolved(width:width,height:height)
        if actual.isProRes {return nil}
        if quality == .custom {
            guard customMbps.isFinite,customMbps>=0.25,customMbps<=240 else {return nil}
            return Int((customMbps*1_000_000).rounded())
        }
        let factor:Double=actual == .hevc ? 0.72 : 1
        let rate=Double(width)*Double(height)*Double(fps)*quality.bitsPerPixel*factor
        return Int(min(240_000_000,max(250_000,rate)).rounded())
    }
    func videoSettings(width:Int,height:Int,fps:Int)->[String:Any] {
        let actual=codec.resolved(width:width,height:height)
        var settings:[String:Any]=[AVVideoCodecKey:actual.avCodec,AVVideoWidthKey:width,AVVideoHeightKey:height]
        if let rate=bitRate(width:width,height:height,fps:fps) {
            settings[AVVideoCompressionPropertiesKey]=[
                AVVideoAverageBitRateKey:rate,
                AVVideoExpectedSourceFrameRateKey:fps,
                AVVideoMaxKeyFrameIntervalKey:max(1,fps*2)
            ]
        }
        // ProRes uses codec-managed intraframe compression, without an AVC/HEVC bitrate dictionary.
        return settings
    }
}

struct ExportRequest {
    var width:Int
    var height:Int
    var fps:Int
    var duration:Double
    var matchSource:Bool
    var encoding:ExportEncoding
    var frameCount:Int { max(1,Int((duration*Double(fps)).rounded())) }
    var actualDuration:Double {Double(frameCount)/Double(fps)}
}

// Target-size estimate, not a guaranteed upper bound. The encoder is VBR.
struct ExportStorageEstimate {
    static let minimumFree:Int64=128*1024*1024
    static let reserve:Double=256*1024*1024
    let finalBytes:Int64
    let workingBytes:Int64
    init(request:ExportRequest,hasAudio:Bool,liveMicrophone:Bool) {
        let seconds=request.actualDuration
        let videoRate:Double
        if let rate=request.encoding.bitRate(width:request.width,height:request.height,fps:request.fps) {
            videoRate=Double(rate)
        } else {
            // Approximate ProRes target data rate relative to 1080p30; actual
            // intraframe output depends on image content and the encoder.
            let reference=request.encoding.codec == .proResHQ ? 220_000_000.0 : 147_000_000.0
            let pixelRate=Double(request.width)*Double(request.height)*Double(request.fps)
            videoRate=reference*pixelRate/62_208_000.0
        }
        let video=videoRate*seconds/8
        let audio=hasAudio ? 320_000.0*seconds/8 : 0
        let result=(video+audio)*1.015
        finalBytes=Int64(result.rounded(.up))
        // Linked audio needs only a small AAC staging file. Live microphone
        // capture still needs the PCM recording and a second movie for muxing.
        let temporary=liveMicrophone ? video+seconds*384_000+audio : audio
        workingBytes=Int64(((result+temporary)*1.20+Self.reserve).rounded(.up))
    }
    static func describe(_ bytes:Int64)->String {
        ByteCountFormatter.string(fromByteCount:max(0,bytes),countStyle:.file)
    }
    static func available(at directory:URL)->Int64? {
        // Check the actual destination volume (including removable disks),
        // not the system disk or the potentially purgeable Storage display.
        if let info=try? FileManager.default.attributesOfFileSystem(forPath:directory.path),
           let free=info[.systemFreeSize] as? NSNumber {
            return max(0,free.int64Value)
        }
        if let values=try? directory.resourceValues(forKeys:[.volumeAvailableCapacityKey]),
           let free=values.volumeAvailableCapacity {return max(0,Int64(free))}
        return nil
    }
}

private final class ExportSettingsContent:NSView {
    override var isFlipped:Bool {true}
}

// Used by both the Studio timeline and the standard Export button. The dialog
// edits an independent draft, then commits only after the destination is chosen.
final class ExportSettingsDialog:NSObject,NSTextFieldDelegate {
    private let sourceDuration:Double?
    private let hasAudio:Bool
    private let liveMicrophone:Bool
    private let widthField=NSTextField(string:"1920")
    private let heightField=NSTextField(string:"1080")
    private let fpsField=NSTextField(string:"60")
    private let durationField=NSTextField(string:"15")
    private let bitrateField=NSTextField(string:"16")
    private let resolution=NSPopUpButton(frame:.zero,pullsDown:false)
    private let frameRate=NSPopUpButton(frame:.zero,pullsDown:false)
    private let durationMode=NSPopUpButton(frame:.zero,pullsDown:false)
    private let codecMenu=NSPopUpButton(frame:.zero,pullsDown:false)
    private let qualityMenu=NSPopUpButton(frame:.zero,pullsDown:false)
    private let codecHelp=NSTextField(labelWithString:"")
    private let summary=NSTextField(labelWithString:"")
    private let validation=NSTextField(labelWithString:"")
    private let bitrateLabel=NSTextField(labelWithString:"Target bitrate")
    private weak var continueButton:NSButton?
    private var updating=false
    private var manualDuration:String
    private var manualBitrate:String
    private let resolutions:[(String,Int,Int)]=[
        ("Custom",0,0),("HD · 1280 × 720",1280,720),("Full HD · 1920 × 1080",1920,1080),
        ("QHD · 2560 × 1440",2560,1440),("4K UHD · 3840 × 2160",3840,2160),
        ("DCI 4K · 4096 × 2160",4096,2160),("8K UHD · 7680 × 4320",7680,4320),
        ("Vertical HD · 1080 × 1920",1080,1920),("Vertical 4K · 2160 × 3840",2160,3840),
        ("Square · 1080 × 1080",1080,1080),("Square 4K · 2160 × 2160",2160,2160),
        ("SD · 720 × 480",720,480)
    ]
    private let fpsValues=[0,24,25,30,48,50,60,90,120]

    init(width:String,height:String,fps:String,duration:String,matchSource:Bool,
         sourceDuration:Double?,sourceTitle:String,hasAudio:Bool,liveMicrophone:Bool=false,encoding:ExportEncoding) {
        self.sourceDuration=sourceDuration
        self.hasAudio=hasAudio;self.liveMicrophone=liveMicrophone
        self.manualDuration=duration
        self.manualBitrate=String(format:"%.3f",encoding.customMbps)
        super.init()
        widthField.stringValue=width;heightField.stringValue=height;fpsField.stringValue=fps
        durationField.stringValue=duration;bitrateField.stringValue=manualBitrate
        resolution.addItems(withTitles:resolutions.map{$0.0})
        frameRate.addItems(withTitles:fpsValues.map{$0==0 ? "Custom" : "\($0) fps"})
        durationMode.addItem(withTitle:"Custom duration")
        if sourceDuration != nil {durationMode.addItem(withTitle:sourceTitle)}
        durationMode.selectItem(at:matchSource && sourceDuration != nil ? 1 : 0)
        codecMenu.addItems(withTitles:ExportCodec.allCases.map{$0.title})
        codecMenu.selectItem(at:ExportCodec.allCases.firstIndex(of:encoding.codec) ?? 0)
        qualityMenu.addItems(withTitles:ExportQuality.allCases.map{$0.title})
        qualityMenu.selectItem(at:ExportQuality.allCases.firstIndex(of:encoding.quality) ?? 1)
        for popup in [resolution,frameRate,durationMode,codecMenu,qualityMenu] {
            popup.target=self;popup.action=#selector(selectionChanged(_:))
            popup.font=NSFont.systemFont(ofSize:13)
        }
        for field in [widthField,heightField,fpsField,durationField,bitrateField] {
            field.delegate=self;field.alignment = .right
            field.font=NSFont.monospacedDigitSystemFont(ofSize:13,weight:.regular)
            field.isBezeled=true;field.bezelStyle = .roundedBezel
        }
        if durationMode.indexOfSelectedItem==1,let source=sourceDuration {
            durationField.stringValue=String(format:"%.6f",source)
        }
        syncPresets();refresh()
    }

    private var selectedCodec:ExportCodec {ExportCodec.allCases[max(0,codecMenu.indexOfSelectedItem)]}
    private var selectedQuality:ExportQuality {ExportQuality.allCases[max(0,qualityMenu.indexOfSelectedItem)]}
    private func value(_ field:NSTextField)->String {
        (field.currentEditor()?.string ?? field.stringValue).trimmingCharacters(in:.whitespacesAndNewlines)
    }
    private func decimal(_ field:NSTextField)->Double? {
        Double(value(field).replacingOccurrences(of:",",with:"."))
    }
    private func syncPresets() {
        let w=Int(value(widthField)),h=Int(value(heightField))
        resolution.selectItem(at:resolutions.firstIndex(where:{$0.1==w && $0.2==h && $0.1>0}) ?? 0)
        frameRate.selectItem(at:fpsValues.firstIndex(of:Int(value(fpsField)) ?? 0) ?? 0)
    }
    private func readRequest()->(ExportRequest?,String) {
        guard let w=Int(value(widthField)),let h=Int(value(heightField)),
              (16...8192).contains(w),(16...8192).contains(h),w%2==0,h%2==0 else {
            return (nil,"Use even dimensions between 16 and 8192 pixels.")
        }
        guard let fps=Int(value(fpsField)),(1...120).contains(fps) else {return (nil,"Frame rate must be 1–120 fps.")}
        let matched=durationMode.indexOfSelectedItem==1
        let length=matched ? sourceDuration : decimal(durationField)
        guard let length=length,length.isFinite,length>0,length<=3600 else {
            return (nil,"Duration must be greater than zero and at most 3600 seconds.")
        }
        let rate=selectedQuality == .custom && !selectedCodec.isProRes ? decimal(bitrateField) : Double(manualBitrate)
        if selectedQuality == .custom && !selectedCodec.isProRes {
            guard let rate=rate,rate.isFinite,rate>=0.25,rate<=240 else {return (nil,"Custom bitrate must be 0.25–240 Mb/s.")}
        }
        let encoding=ExportEncoding(codec:selectedCodec,quality:selectedQuality,customMbps:rate ?? 16)
        return (ExportRequest(width:w,height:h,fps:fps,duration:length,matchSource:matched,encoding:encoding),"")
    }

    @objc private func selectionChanged(_ sender:NSPopUpButton) {
        if sender === resolution,resolutions.indices.contains(sender.indexOfSelectedItem) {
            let item=resolutions[sender.indexOfSelectedItem]
            if item.1>0 {widthField.stringValue=String(item.1);heightField.stringValue=String(item.2)}
        }
        if sender === frameRate,fpsValues.indices.contains(sender.indexOfSelectedItem) {
            let fps=fpsValues[sender.indexOfSelectedItem]
            if fps>0 {fpsField.stringValue=String(fps)}
        }
        if sender === durationMode {
            if sender.indexOfSelectedItem==1,let source=sourceDuration {
                manualDuration=value(durationField);durationField.stringValue=String(format:"%.6f",source)
            } else {durationField.stringValue=manualDuration}
        }
        if sender === qualityMenu && selectedQuality == .custom {bitrateField.stringValue=manualBitrate}
        if sender === codecMenu && selectedQuality == .custom && !selectedCodec.isProRes {bitrateField.stringValue=manualBitrate}
        refresh()
    }
    func controlTextDidChange(_ obj:Notification) {
        guard !updating else {return}
        if let field=obj.object as? NSTextField {
            if field === bitrateField && selectedQuality == .custom {manualBitrate=value(field)}
            if field === durationField && durationMode.indexOfSelectedItem==0 {manualDuration=value(field)}
            if field === widthField || field === heightField || field === fpsField {syncPresets()}
        }
        refresh()
    }

    private func refresh() {
        updating=true;defer {updating=false}
        durationField.isEnabled=durationMode.indexOfSelectedItem==0
        durationMode.isEnabled=sourceDuration != nil
        codecHelp.stringValue=selectedCodec.description
        qualityMenu.isEnabled = !selectedCodec.isProRes
        bitrateField.isEnabled = !selectedCodec.isProRes && selectedQuality == .custom
        bitrateLabel.stringValue=selectedCodec.isProRes ? "Bitrate" : "Target bitrate (Mb/s)"
        let (request,error)=readRequest()
        validation.stringValue=error
        continueButton?.isEnabled=request != nil
        guard let r=request else {summary.stringValue="";return}
        let actual=r.encoding.codec.resolved(width:r.width,height:r.height)
        let timing=String(format:"%.3f s",r.actualDuration)
        let shape="\(r.width) × \(r.height) · \(r.fps) fps · \(r.frameCount) frames · "+timing
        if let bits=r.encoding.bitRate(width:r.width,height:r.height,fps:r.fps) {
            if selectedQuality != .custom {bitrateField.stringValue=String(format:"%.2f",Double(bits)/1_000_000)}
        } else {
            bitrateField.stringValue="Automatic"
        }
        let storage=ExportStorageEstimate(request:r,hasAudio:hasAudio,liveMicrophone:liveMicrophone)
        let size=ExportStorageEstimate.describe(storage.finalBytes)
        let disk=ExportStorageEstimate.describe(storage.workingBytes)
        summary.stringValue=shape+"\n"+actual.title+" · ≈ "+size+" output\nRecommended free space: "+disk
    }

    func run(project:Bool)->ExportRequest? {
        let alert=NSAlert()
        alert.messageText=project ? "Export Studio video" : "Export video"
        alert.informativeText=project ? "Render the recorded timeline and its soundtrack from the beginning." : "Choose the format and render settings for your video."
        continueButton=alert.addButton(withTitle:"Continue…")
        alert.addButton(withTitle:"Cancel")
        let content=ExportSettingsContent(frame:NSRect(x:0,y:0,width:476,height:394))
        func put(_ view:NSView,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) {
            view.frame=NSRect(x:x,y:y,width:w,height:h);content.addSubview(view)
        }
        func label(_ text:String,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat) {
            let l=NSTextField(labelWithString:text);l.font=NSFont.systemFont(ofSize:12,weight:.medium)
            l.textColor = .secondaryLabelColor;put(l,x,y,w,18)
        }
        label("Resolution",0,0,476);put(resolution,0,19,476,28)
        label("Width (px)",0,54,142);put(widthField,0,73,142,26)
        label("Height (px)",158,54,142);put(heightField,158,73,142,26)
        label("FPS",316,54,160);put(fpsField,316,73,160,26)
        label("Frame rate preset",0,109,226);put(frameRate,0,128,226,28)
        label("Duration source",242,109,234);put(durationMode,242,128,234,28)
        label("Duration (seconds)",0,164,226);put(durationField,0,183,226,26)
        label("Codec / container",242,164,234);put(codecMenu,242,183,234,28)
        label("Quality",0,220,226);put(qualityMenu,0,239,226,28)
        bitrateLabel.font=NSFont.systemFont(ofSize:12,weight:.medium)
        bitrateLabel.textColor = .secondaryLabelColor;put(bitrateLabel,242,220,234,18)
        put(bitrateField,242,239,234,26)
        codecHelp.font=NSFont.systemFont(ofSize:11);codecHelp.textColor = .secondaryLabelColor
        codecHelp.lineBreakMode = .byWordWrapping;codecHelp.maximumNumberOfLines=2
        put(codecHelp,0,276,476,27)
        summary.font=NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium)
        summary.lineBreakMode = .byWordWrapping;summary.maximumNumberOfLines=3
        put(summary,0,309,476,54)
        validation.font=NSFont.systemFont(ofSize:11,weight:.medium);validation.textColor = .systemRed
        validation.lineBreakMode = .byWordWrapping;put(validation,0,365,476,24)
        alert.accessoryView=content
        refresh()
        guard alert.runModal() == .alertFirstButtonReturn else {return nil}
        return readRequest().0
    }
}
