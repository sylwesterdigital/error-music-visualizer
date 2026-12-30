# Error

A native macOS Metal music visualizer and live performance recording instrument by Sylwester Digital.

**Version 0.1.4** extends the native macOS application: a separate output window, responsive performance controls, and a dockable or independent audio-synchronized recording timeline.

Studio and live video export share a dedicated dialog for resolution, duration, frame rate, codec and bitrate. Choose H.264 or HEVC MP4 for distribution, or ProRes MOV for editing.

## Install

Download the notarized `Error-0.1.4-universal.dmg` from [GitHub Releases](https://github.com/sylwesterdigital/error-music-visualizer/releases). Open the disk image and drag Error into Applications. The app requires macOS 13 or later and a Metal-compatible Mac. No compiler, Python, FFmpeg or web server is required to use the installed application.

- **D:** detach/reattach live controls.
- **R:** open the timeline. Dock/Float or **Command–Shift–R** switches its placement.
- **Space:** play/pause audio in the recording session.
- **1–9:** switch visual effects; **[ / ]:** change presets.
- **S, H or Escape:** show/hide performance controls.

The first native launch copies v34 presets and projects from the old MetalLiveEffects Application Support directory into `~/Library/Application Support/Error/`. It leaves the original files untouched. Camera and microphone access is requested only when an input is enabled.

## Updates

Open **Error → Check for Updates…** to install a new release without manually downloading a DMG. Automatic checks are enabled by default and can be switched off in the Error menu. Installation requires approval; checks and relaunch are deferred during playback, live recording, unsaved project changes and video exports. Existing user presets and projects stay in Application Support.

## Developer

Open [the Xcode project](app/Error.xcodeproj) or see [build and release instructions](app/README.md).

Drop trusted `ERROR_MUSIC_VISUALIZER_RELEASE_vX.Y.Z.zip` source releases into `updates/` while `watch-updates.sh` is running on the development Mac. The watcher never deploys a website. Source, tags, notarized DMGs, signed Sparkle update archives and appcasts are published to this repository and its GitHub Releases.
