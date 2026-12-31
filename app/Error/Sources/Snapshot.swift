import AppKit
import Foundation
import Metal
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum SnapshotError:LocalizedError {
    case unavailable, invalidSize, allocation, encoding, writeFailed
    var errorDescription:String? {
        switch self {
        case .unavailable:return "Wait for the output to render a frame."
        case .invalidSize:return "Use dimensions between 1 and 8192 pixels."
        case .allocation:return "Not enough GPU memory for this snapshot. Choose a smaller size."
        case .encoding:return "Metal could not render the snapshot."
        case .writeFailed:return "Could not write the PNG. Check free space and folder permissions."
        }
    }
}

struct SnapshotSize:Equatable {
    let width:Int
    let height:Int
    var valid:Bool {(1...8192).contains(width) && (1...8192).contains(height)}
    var description:String {"\(width) × \(height)"}
}

// The snapshot is made of the exact last scene uniforms and source frame, not
// the selected preset or a new sample of a moving camera.
struct SnapshotScene {
    var params:Params
    let liquid:LiquidSettings
    let packed:[SIMD4<Float>]
    let geometry:GeometrySettings
    let camera:CameraFrame?
    let postFX:PostFXSettings
    let history:MTLTexture?
    let size:SnapshotSize
    func encode(_ command:MTLCommandBuffer,output:MTLTexture,renderer:FrameRenderer)->Bool {
        var p=params
        p.aspect=Float(output.width)/Float(output.height)
        return renderer.encode(command,output:output,params:p,liquid:liquid,packed:packed,
                               geometry:geometry,camera:camera,postFX:postFX,historyOverride:history)
    }
}

// A one-shot Metal readback. The command is submitted on the same queue as
// preview rendering; subsequent frames cannot overwrite the captured bytes.
final class SnapshotReadback {
    let command:MTLCommandBuffer
    let buffer:MTLBuffer
    let size:SnapshotSize
    let bytesPerRow:Int
    init(device:MTLDevice,command:MTLCommandBuffer,texture:MTLTexture) throws {
        let size=SnapshotSize(width:texture.width,height:texture.height)
        guard size.valid,texture.pixelFormat == .bgra8Unorm else {throw SnapshotError.invalidSize}
        let stride=(size.width*4+255)/256*256
        let length=stride*size.height
        guard length<=device.maxBufferLength,
              let buffer=device.makeBuffer(length:length,options:.storageModeShared) else {throw SnapshotError.allocation}
        guard let blit=command.makeBlitCommandEncoder() else {throw SnapshotError.encoding}
        blit.copy(from:texture,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                  sourceSize:MTLSize(width:size.width,height:size.height,depth:1),
                  to:buffer,destinationOffset:0,destinationBytesPerRow:stride,destinationBytesPerImage:length)
        blit.endEncoding()
        self.command=command;self.buffer=buffer;self.size=size;self.bytesPerRow=stride
    }
    // No AppKit screenshot, resizing, colour channel loop or lossy compression.
    // Little-endian 32-bit RGB with the unused high byte maps Metal BGRA to
    // opaque RGB. The encoded PNG includes an sRGB colour profile.
    func save(to url:URL) throws {
        command.waitUntilCompleted()
        guard command.status == .completed else {throw command.error ?? SnapshotError.encoding}
        let length=bytesPerRow*size.height
        let bytes=Data(bytesNoCopy:buffer.contents(),count:length,deallocator:.none)
        let info=CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipFirst.rawValue))
        guard let provider=CGDataProvider(data:bytes as CFData),
              let space=CGColorSpace(name:CGColorSpace.sRGB),
              let image=CGImage(width:size.width,height:size.height,bitsPerComponent:8,bitsPerPixel:32,
                                bytesPerRow:bytesPerRow,space:space,bitmapInfo:info,provider:provider,
                                decode:nil,shouldInterpolate:false,intent:.defaultIntent) else {throw SnapshotError.encoding}
        // Stage only the PNG beside its destination and commit without replacing
        // another image. A failed save leaves no partially written final file.
        let temporary=url.deletingLastPathComponent().appendingPathComponent(".error-snapshot-"+UUID().uuidString+".png")
        defer {try? FileManager.default.removeItem(at:temporary)}
        guard let destination=CGImageDestinationCreateWithURL(temporary as CFURL,UTType.png.identifier as CFString,1,nil) else {throw SnapshotError.writeFailed}
        CGImageDestinationAddImage(destination,image,nil)
        guard CGImageDestinationFinalize(destination) else {throw SnapshotError.writeFailed}
        try FileManager.default.moveItem(at:temporary,to:url)
        withExtendedLifetime(buffer) {}
    }
    static func destination(in folder:URL,size:SnapshotSize,date:Date=Date())->URL {
        let format=DateFormatter()
        format.locale=Locale(identifier:"en_US_POSIX")
        format.dateFormat="yyyyMMdd-HHmmss-SSS"
        let suffix=UUID().uuidString.prefix(8)
        let name="Error-\(format.string(from:date))-\(size.width)x\(size.height)-\(suffix).png"
        return folder.appendingPathComponent(name,isDirectory:false)
    }
}

// Snapshot preferences are global, not mixed into an individual visual preset.
struct SnapshotPreferences {
    var outputSize=true
    var custom=SnapshotSize(width:3840,height:2160)
    var rememberFolder=true
    var folder:URL?
    static func load(_ defaults:UserDefaults = .standard)->SnapshotPreferences {
        var result=SnapshotPreferences()
        result.outputSize=defaults.object(forKey:"Error.Snapshot.outputSize") as? Bool ?? true
        result.rememberFolder=defaults.object(forKey:"Error.Snapshot.rememberFolder") as? Bool ?? true
        let size=SnapshotSize(width:defaults.integer(forKey:"Error.Snapshot.width"),height:defaults.integer(forKey:"Error.Snapshot.height"))
        if size.valid {result.custom=size}
        if result.rememberFolder,let path=defaults.string(forKey:"Error.Snapshot.folder"),!path.isEmpty {
            result.folder=URL(fileURLWithPath:path,isDirectory:true)
        }
        return result
    }
    func store(_ defaults:UserDefaults = .standard) {
        defaults.set(outputSize,forKey:"Error.Snapshot.outputSize")
        defaults.set(custom.width,forKey:"Error.Snapshot.width")
        defaults.set(custom.height,forKey:"Error.Snapshot.height")
        defaults.set(rememberFolder,forKey:"Error.Snapshot.rememberFolder")
        if rememberFolder,let folder=folder {defaults.set(folder.path,forKey:"Error.Snapshot.folder")}
        else {defaults.removeObject(forKey:"Error.Snapshot.folder")}
    }
    static func usable(_ url:URL)->Bool {
        var isDirectory:ObjCBool=false
        return FileManager.default.fileExists(atPath:url.path,isDirectory:&isDirectory) && isDirectory.boolValue &&
            FileManager.default.isWritableFile(atPath:url.path)
    }
    static func chooseFolder(current:URL?)->URL? {
        let panel=NSOpenPanel()
        panel.title="Snapshot folder"
        panel.message="Choose where Error will save PNG snapshots."
        panel.prompt="Use Folder"
        panel.canChooseFiles=false;panel.canChooseDirectories=true
        panel.allowsMultipleSelection=false;panel.canCreateDirectories=true
        if let current=current,usable(current) {panel.directoryURL=current}
        else {panel.directoryURL=FileManager.default.urls(for:.picturesDirectory,in:.userDomainMask).first}
        guard panel.runModal() == .OK,let url=panel.url else {return nil}
        return url
    }
}

private final class SnapshotSettingsContent:NSView {
    override var isFlipped:Bool {true}
}

final class SnapshotSettingsDialog:NSObject {
    private var draft:SnapshotPreferences
    private let mode=NSPopUpButton(frame:.zero,pullsDown:false)
    private let width=NSTextField(string:"3840")
    private let height=NSTextField(string:"2160")
    private let remember=NSButton(checkboxWithTitle:"Remember folder for one-click captures",target:nil,action:nil)
    private let folderLabel=NSTextField(labelWithString:"Ask on first snapshot")
    private let error=NSTextField(labelWithString:"")
    private let outputInfo:NSTextField
    private let presets:[(String,SnapshotSize)]=[
        ("HD · 1280 × 720",SnapshotSize(width:1280,height:720)),
        ("Full HD · 1920 × 1080",SnapshotSize(width:1920,height:1080)),
        ("2K · 2560 × 1440",SnapshotSize(width:2560,height:1440)),
        ("4K UHD · 3840 × 2160",SnapshotSize(width:3840,height:2160)),
        ("8K UHD · 7680 × 4320",SnapshotSize(width:7680,height:4320)),
        ("Portrait HD · 1080 × 1920",SnapshotSize(width:1080,height:1920)),
        ("Portrait 4K · 2160 × 3840",SnapshotSize(width:2160,height:3840)),
        ("Square · 2160 × 2160",SnapshotSize(width:2160,height:2160))
    ]
    init(preferences:SnapshotPreferences,output:SnapshotSize?) {
        draft=preferences
        outputInfo=NSTextField(labelWithString:"Output: "+(output?.description ?? "not yet rendered"))
        super.init()
        mode.addItems(withTitles:["Current output (actual pixels)","Custom resolution"]+presets.map{$0.0})
        mode.selectItem(at:preferences.outputSize ? 0 : 1)
        mode.target=self;mode.action=#selector(changed(_:))
        remember.state=preferences.rememberFolder ? .on : .off
        width.stringValue=String(preferences.custom.width)
        height.stringValue=String(preferences.custom.height)
        for item in [width,height] {
            item.alignment = .right
            item.font=NSFont.monospacedDigitSystemFont(ofSize:14,weight:.medium)
            item.isBezeled=true;item.bezelStyle = .roundedBezel
        }
        folderLabel.lineBreakMode = .byTruncatingMiddle
        folderLabel.font=NSFont.systemFont(ofSize:12)
        outputInfo.textColor = .secondaryLabelColor
        error.textColor = .systemRed;error.font=NSFont.systemFont(ofSize:12)
        sync()
    }
    private func sync() {
        width.isEnabled=mode.indexOfSelectedItem != 0
        height.isEnabled=mode.indexOfSelectedItem != 0
        folderLabel.stringValue=draft.folder?.path ?? "Ask on first snapshot"
        folderLabel.toolTip=draft.folder?.path
    }
    @objc private func changed(_ sender:NSPopUpButton) {
        let i=sender.indexOfSelectedItem-2
        if presets.indices.contains(i) {
            width.stringValue=String(presets[i].1.width);height.stringValue=String(presets[i].1.height)
        }
        sync()
    }
    private func readSize()->SnapshotSize? {
        guard let w=Int((width.currentEditor()?.string ?? width.stringValue).trimmingCharacters(in:.whitespacesAndNewlines)),
              let h=Int((height.currentEditor()?.string ?? height.stringValue).trimmingCharacters(in:.whitespacesAndNewlines)) else {return nil}
        let size=SnapshotSize(width:w,height:h)
        return size.valid ? size : nil
    }
    func run()->SnapshotPreferences? {
        let alert=NSAlert()
        alert.messageText="Snapshot settings"
        alert.informativeText="Save the clean Metal output as a lossless PNG. Custom resolutions are rendered directly."
        alert.addButton(withTitle:"Save")
        alert.addButton(withTitle:"Choose Folder…")
        alert.addButton(withTitle:"Cancel")
        let content=SnapshotSettingsContent(frame:NSRect(x:0,y:0,width:440,height:206))
        func put(_ view:NSView,_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat) {
            view.frame=NSRect(x:x,y:y,width:w,height:h);content.addSubview(view)
        }
        put(mode,0,0,440,28);put(outputInfo,0,34,440,20)
        put(NSTextField(labelWithString:"Width (px)"),0,60,210,20)
        put(NSTextField(labelWithString:"Height (px)"),230,60,210,20)
        put(width,0,82,210,28);put(height,230,82,210,28)
        put(remember,0,124,440,24);put(folderLabel,0,150,440,25);put(error,0,181,440,20)
        alert.accessoryView=content
        while true {
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                let useOutput=mode.indexOfSelectedItem==0
                if let size=readSize() {draft.custom=size}
                else if !useOutput {error.stringValue="Use dimensions from 1 to 8192 pixels.";continue}
                draft.outputSize=useOutput
                draft.rememberFolder=remember.state == .on
                if !draft.rememberFolder {draft.folder=nil}
                return draft
            case .alertSecondButtonReturn:
                if let url=SnapshotPreferences.chooseFolder(current:draft.folder) {
                    draft.folder=url;remember.state = .on
                }
                sync()
            default:return nil
            }
        }
    }
}
