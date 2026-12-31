# Error

A native macOS Metal music visualizer and live performance recording instrument by Sylwester Digital.

**Version 0.1.10** improves native output quality and retains one-click lossless PNG snapshots at native or custom resolution. The native macOS application includes a separate output window, responsive performance controls, and a dockable or independent audio-synchronized recording timeline.

Studio and live video export share a dedicated dialog for resolution, duration, frame rate, codec and bitrate. Choose H.264 or HEVC MP4 for distribution, or ProRes MOV for editing.

## Install

Download the notarized `Error-0.1.10-universal.dmg` from [GitHub Releases](https://github.com/sylwesterdigital/error-music-visualizer/releases). Open the disk image and drag Error into Applications. The app requires macOS 13 or later and a Metal-compatible Mac. No compiler, Python, FFmpeg or web server is required to use the installed application.

- **D:** detach/reattach live controls.
- **R:** open the timeline. Dock/Float or **Command–Shift–R** switches its placement.
- **Space:** play/pause audio in the recording session.
- **1–9:** switch visual effects; **[ / ]:** change presets.
- **S, H or Escape:** show/hide performance controls.

The first native launch copies v34 presets and projects from the old MetalLiveEffects Application Support directory into `~/Library/Application Support/Error/`. It leaves the original files untouched. Camera and microphone access is requested only when an input is enabled.

## Visual inputs in Studio

Use the **Source** button in Studio or **Inputs → Video input** to link a video file. Choose Procedural only, Video file or Webcam / takes. Video files are silent visual sources; the linked music controls transport, audio reactivity and final export. Use the warp, overlay, mirror, blend and loop controls, including the Video automation group, to perform and edit them. With the webcam running and the project armed, Play records raw camera frames on the soundtrack clock; Pause finishes the take. Replaying unarmed uses the captured takes. Source-file and camera take intervals appear on the Video strip. The latest take wins in overlaps. Camera gaps fall back to the procedural shader on export.

The project JSON links the imported movie and local camera take paths; it does not embed media. Keep the linked music, movie and captured files when moving projects. Raw takes are retained in the application's Video Takes folder, independently of the project JSON.

## Updates

Open **Error → Check for Updates…** to install a new release without manually downloading a DMG. Automatic checks are enabled by default and can be switched off in the Error menu. Installation requires approval; checks and relaunch are deferred during playback, live recording, unsaved project changes and video exports. Existing user presets and projects stay in Application Support.

## Developer

Open [the Xcode project](app/Error.xcodeproj) or see [build and release instructions](app/README.md).

Drop trusted `ERROR_MUSIC_VISUALIZER_RELEASE_vX.Y.Z.zip` source releases into `updates/` while `watch-updates.sh` is running on the development Mac. The watcher never deploys a website. Source, tags, notarized DMGs, signed Sparkle update archives and appcasts are published to this repository and its GitHub Releases.
