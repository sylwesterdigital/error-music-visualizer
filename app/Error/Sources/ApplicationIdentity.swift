import Foundation
import AppKit

enum ApplicationIdentity {
    static let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "0.1.2"
    static let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "3"
    static let dataDirectory=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Error",isDirectory:true)
    static func migratePOCData() {
        let fm=FileManager.default
        let old=fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/MetalLiveEffects",isDirectory:true)
        let marker=dataDirectory.appendingPathComponent(".poc34-migrated")
        guard !fm.fileExists(atPath:marker.path) else {return}
        do {
            try fm.createDirectory(at:dataDirectory,withIntermediateDirectories:true)
            for name in ["presets.json","Projects"] {
                let from=old.appendingPathComponent(name),to=dataDirectory.appendingPathComponent(name)
                if fm.fileExists(atPath:from.path),!fm.fileExists(atPath:to.path) {try fm.copyItem(at:from,to:to)}
            }
            if let previous=UserDefaults.standard.persistentDomain(forName:"local.metalliveeffects.renderer") {
                for (key,value) in previous where key.hasPrefix("MetalLiveEffects.") || key.hasPrefix("NSWindow Frame MetalLiveEffects.") {
                    if UserDefaults.standard.object(forKey:key)==nil {UserDefaults.standard.set(value,forKey:key)}
                }
            }
            try Data("Migrated from POC v34. Original files retained.\n".utf8).write(to:marker,options:.atomic)
        } catch {
            NSLog("Error data migration: %@",error.localizedDescription)
            // Never delete, overwrite or move the POC source files.
        }
    }
}

struct LaunchSettings {
    var width=1280,height=720
    var speed:Float=0.1,turbulence:Float=1.4,scale:Float=1.2
    var mode:Int32=8
    var fullscreen=false
    static func parse(_ args:[String])->LaunchSettings {
        var s=LaunchSettings()
        // The Finder supplies no parameters. Retain the POC's positional launch
        // contract for developer workflows, and support convenient named options.
        if args.count>=8,let w=Int(args[1]),let h=Int(args[2]),let speed=Float(args[3]),
           let turbulence=Float(args[4]),let scale=Float(args[5]),let mode=Int32(args[6]),let fs=Int(args[7]) {
            s.width=w;s.height=h;s.speed=speed;s.turbulence=turbulence;s.scale=scale;s.mode=mode;s.fullscreen=fs==1
        } else {
            let effects=["fluid","swirl","waves","fractal","tunnel","kaleidoscope","plasma","vortex","fire"]
            var i=1
            while i<args.count {
                let key=args[i]
                if key=="--fullscreen" {s.fullscreen=true;i+=1;continue}
                guard i+1<args.count else {break}
                let value=args[i+1]
                switch key {
                case "-r","--resolution":
                    let parts=value.replacingOccurrences(of:"×",with:"x").split(separator:"x")
                    if parts.count==2,let w=Int(parts[0]),let h=Int(parts[1]) {s.width=w;s.height=h}
                case "-e","--effect":if let idx=effects.firstIndex(of:value.lowercased()) {s.mode=Int32(idx)}
                case "-s","--speed":if let v=Float(value) {s.speed=v}
                case "-t","--turbulence":if let v=Float(value) {s.turbulence=v}
                case "-z","--scale":if let v=Float(value) {s.scale=v}
                default:i+=1;continue
                }
                i+=2
            }
        }
        s.width=min(16384,max(320,s.width));s.height=min(16384,max(240,s.height))
        s.speed=s.speed.isFinite ? min(4,max(0,s.speed)) : 0.1
        s.turbulence=s.turbulence.isFinite ? min(4,max(0,s.turbulence)) : 1.4
        s.scale=s.scale.isFinite ? min(4,max(0.1,s.scale)) : 1.2
        s.mode=min(8,max(0,s.mode))
        return s
    }
}
