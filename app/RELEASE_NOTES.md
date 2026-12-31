# Error 0.1.10

## Output quality
- Render directly into the Metal drawable; snapshot caching is a same-size GPU copy of the completed frame, after rendering.
- Explicitly track actual backing pixels across Retina and non-Retina displays, resizing and fullscreen. Display the last rendered pixel dimensions in Live UI.
- Pixelation at its minimum is a true bypass even with full bass reactivity. Deliberate pixelation, halftone and post FX are retained; existing projects with the minimum pixelation value no longer receive unintended bass-driven pixelation.
- Native smoke test checks exact rendered pixels with the pixelation bypass and an intentionally pixelated render. Display-specific visual verification requires macOS.

Includes the 0.1.9 Swift compiler correction for the native PNG smoke test.

One-click PNG snapshots from the Metal output.

## Snapshot
- Capture menu and ⌘⇧S shortcut, Snapshot button in attached output controls, PNG button in detached Live UI and a Snapshot card on Export.
- First-use folder picker; remembered destination can be disabled or changed through Snapshot Settings (⌘⌥S).
- Exact output pixel size or newly rendered custom dimensions (1–8192 px per side), including landscape, portrait, square and 8K presets.
- Native snapshot reads the last composite without UI. Custom render preserves shader state, audio bands, camera/video frame, pointer and liquid state, and prior-frame feedback history; custom aspect ratio and pixel-based effects can alter composition.
- Lossless opaque sRGB PNG, unique dated filename, non-overwriting staged save and background encoding. Existing video export and presets are preserved.
- Native smoke test verifies real PNG channel order and odd-size custom Metal rendering with feedback. Actual display and performance testing remain Mac-specific.

## Disk-efficient video export
- Linked soundtracks are prepared as a small AAC file and appended to the same native writer as rendered video. No full-size video-only copy is created and no second video mux is needed.
- Check free space on the actual selected destination volume. The export dialog estimates both final size and working storage, including ProRes estimates.
- Low-space warning before rendering, periodic free-space checks, and specific disk-full diagnostics. Existing output is preserved until success; incomplete staging files are removed.
- Live microphone export retains its separate capture-and-mux path, with its higher working-space estimate. Network fast-start output relocation is disabled for local movie exports.
- Video resolution, codec and bitrate remain user-selected; no automatic quality reduction.

## Live UI and Studio

- Fixed export progress strip across every Live UI tab, independent of the paused Metal preview.
- Matching progress strip in the floating timeline; docked timeline shares the Live UI header. Shows filename, percent, rendering/recording/finalizing phase and a dismissible success or failure result.
- Progress includes AAC preparation and writer finalization (or post-capture microphone mux); 100% is published only after the output is committed to disk.
- Larger green Play/Pause and red Record/Armed/Recording controls in Studio with clear text, icons and distinct active states. Prominent playback buttons in the Perform and Inputs panels.
- Existing project, webcam, visual-file, preset, export and update workflows are preserved.

## Visual source tracks

- Open a Studio project with the webcam active. Live microphone input stops in Studio so loaded music remains the transport and reactivity source.
- Link a macOS-readable movie through Studio's Source button or the Inputs tab. Its visual frames follow the music clock; its own audio is ignored.
- Procedural only, movie file and webcam/takes source modes; raw video, shader distortion, shader screen overlay, combined warp/overlay, mirror, blend and looping.
- Video-specific automation lanes, a video strip aligned to the audio waveform, and raw H.264 camera takes when armed and playing. Pausing/seeking/disarming finalizes a take; later takes have priority over overlapping earlier footage.
- Camera takes and linked movies use the same Metal renderer in preview and offline export; no live camera resampling in a saved-project render. Gaps without a recorded camera take use the procedural shader.
- Project JSON remains backward compatible and links media paths. Camera files stay in Application Support/Error/Video Takes; moving JSON alone does not copy source media.
- Preview movie decoding uses a coalescing worker; offline export reads independently by timestamp. The native smoke test uses rendered synthetic video to test media decoding, raw take encoding and source-switching export.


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
- MP4 supports Compact, Balanced, High, Maximum and Custom target bitrate (0.25–240 Mb/s). The displayed file size and working-space requirement are rough estimates including audio, container overhead and a safety margin. ProRes uses codec-managed compression and does not imply higher source bit depth or losslessness.
- Output duration is rounded to the nearest frame (minimum one). Custom exports start at timeline zero and do not mutate the project. A shorter export trims audio; a longer export retains the video and leaves the soundtrack silent after its end.
- Resolution, FPS and encoder choices are remembered locally. Studio's Video button shows export progress. Unsupported encoder configurations report errors without silently substituting settings.

## Existing functionality

- Nine original procedural effects, live input, 3D geometry, colour and halftone controls, and fourteen GPU post-processing modes.
- Independent output, performance console and recording timeline, or docked timeline. Window positions and layout preference are remembered.
- Audio-clock automation recording, keyframe editing, portable JSON projects, and preset migration from the POC.
- Native Metal/AVFoundation MP4 export with AAC soundtrack; no external FFmpeg installation.
- Universal Apple Silicon and Intel app for macOS 13 or later, packaged in a Developer ID-signed and notarized DMG by the Mac release watcher.

Hardware codec capability limits very high-resolution and high-FPS exports. Preview of stateful effects after seeking may differ from a render played continuously from the beginning.
