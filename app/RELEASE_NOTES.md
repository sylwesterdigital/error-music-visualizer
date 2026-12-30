# Error 0.1.4

Native macOS release with in-app software updates.

## Release build fix

- Select the universal macOS Sparkle XCFramework slice or standalone framework, even when the release archive contains both.
- Find the complete signing tool set and print the selected paths; report specific rejected candidates when validation fails.
- Retain the pinned official Sparkle version, checksum validation and existing Keychain identity.

## Software updates

- Sparkle 2.11.1 inside the notarized universal application.
- Error menu: Check for Updates… and automatic update checking toggle.
- Automatic checks default to every six hours; installation requires user approval.
- Checks/relaunch are deferred during playback, active input, recording, unsaved project edits and export.
- EdDSA-signed appcast and update archive, with optional incremental patches on subsequent releases.
- GitHub Releases hosts all assets; no additional web deployment or user GitHub credentials.
- Existing application data, presets and projects are retained.


## Studio and video export
- Studio's Video… action and the live Export video… button open the same native settings dialog.
- Choose exact even dimensions or landscape, portrait and square presets, an integer frame rate (1–120 fps), and full project/audio or custom duration (up to 3600 seconds).
- Choose automatic MP4, H.264/AVC MP4, H.265/HEVC MP4, or Apple ProRes 422 / 422 HQ MOV. No external encoder is required.
- MP4 supports Compact, Balanced, High, Maximum and Custom target bitrate (0.25–240 Mb/s). The displayed file size is a rough video-only estimate, excluding audio and container overhead. ProRes uses codec-managed compression and does not imply higher source bit depth or losslessness.
- Output duration is rounded to the nearest frame (minimum one). Custom exports start at timeline zero and do not mutate the project. A shorter export trims audio; a longer export retains the video and leaves the soundtrack silent after its end.
- Resolution, FPS and encoder choices are remembered locally. Studio's Video button shows export progress. Unsupported encoder configurations report errors without silently substituting settings.

## Existing functionality

- Nine original procedural effects, live input, 3D geometry, colour and halftone controls, and fourteen GPU post-processing modes.
- Independent output, performance console and recording timeline, or docked timeline. Window positions and layout preference are remembered.
- Audio-clock automation recording, keyframe editing, portable JSON projects, and preset migration from the POC.
- Native Metal/AVFoundation MP4 export with AAC soundtrack; no external FFmpeg installation.
- Universal Apple Silicon and Intel app for macOS 13 or later, packaged in a Developer ID-signed and notarized DMG by the Mac release watcher.

Hardware codec capability limits very high-resolution and high-FPS exports. Preview of stateful effects after seeking may differ from a render played continuously from the beginning.
