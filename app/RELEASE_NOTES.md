# Error 0.1.1

Native macOS release based on the v34 live Metal visualizer prototype. Build 2 corrects the architecture check that stopped the previous build before signing.

- Nine original procedural effects, live input, 3D geometry, colour and halftone controls, and fourteen GPU post-processing modes.
- Independent output, performance console and recording timeline, or docked timeline. Window positions and layout preference are remembered.
- Audio-clock automation recording, keyframe editing, portable JSON projects, and preset migration from the POC.
- Native Metal/AVFoundation MP4 export with AAC soundtrack; no external FFmpeg installation.
- Universal Apple Silicon and Intel app for macOS 13 or later, packaged in a Developer ID-signed and notarized DMG by the Mac release watcher.

Hardware codec capability limits very high-resolution and high-FPS exports. Preview of stateful effects after seeking may differ from a render played continuously from the beginning.
