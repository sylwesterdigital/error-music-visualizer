# Error · macOS development and releases

## One-time setup on the development Mac

The repository is `git@github.com:sylwesterdigital/error-music-visualizer.git`, branch `main`.
The expected local directory is `/Users/smielniczuk/Documents/works/error-music-visualizer`.

Prerequisites: full Xcode with its command-line tools selected, Python 3.10+, Git, authenticated GitHub CLI (`gh`), and an Apple Developer ID Application certificate including its private key in the logged-in user's Keychain. Use a Developer ID Application certificate for direct distribution; an Apple Development certificate is not sufficient. See [Apple's notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/).

1. Place the standalone `watch-updates.sh` in the repository root. No extraction of the update ZIP is needed.
2. In Terminal:

   ```zsh
   cd /Users/smielniczuk/Documents/works/error-music-visualizer
   chmod +x watch-updates.sh
   ./watch-updates.sh --configure
   ```

   Select your Developer ID Application identity if more than one is available. The watcher uses a Keychain notarytool profile named `ErrorNotary` by default. If the profile does not exist, Apple's interactive credential storage prompt opens; enter your Apple ID, Team ID and app-specific password (or use a separately stored API-key profile). Credentials stay in Keychain; the private local JSON stores only the certificate fingerprint/name and profile name. To select an existing profile explicitly:

   ```zsh
   ./watch-updates.sh --configure --profile MyExistingNotaryProfile
   ```

   If GitHub CLI is not authenticated on this Mac, run `gh auth login --hostname github.com` and authenticate locally. Your SSH agent/account must also be able to push to origin.

3. Put **ERROR_MUSIC_VISUALIZER_RELEASE_v0.1.10.zip** into the repository's `updates/` folder (created by configure). Start:

   ```zsh
   ./watch-updates.sh
   ```

   For a single build and publish, use `./watch-updates.sh --once`. To keep it running after login, opt in with `./watch-updates.sh --install-agent`. Remove it with `--uninstall-agent`. Do not run a second foreground watcher at the same time. Run the LaunchAgent as your login user so it has access to the signing Keychain, Metal device and GitHub authentication.

The watcher won't build on Ubuntu. It performs no web deployment or SSH to the Ubuntu server.

## Upgrading the release watcher from 1.0.0

Stop the old watcher and replace the root script with the standalone watcher 1.1.0 supplied with the 0.1.10 ZIP. Keep your existing .error-release directory and signing/notary configuration. The script in the root must match the script in the incoming ZIP. If an older failed ZIP is still in updates, resolve or move it out of the queue before adding the new release. Start the updated watcher with:

```zsh
chmod +x watch-updates.sh
./watch-updates.sh
```

## Sparkle in-app updates

The distribution build embeds the official pinned Sparkle 2.11.1 universal framework. The watcher downloads it via GitHub CLI and verifies the SHA-256 from the official Sparkle release asset metadata. The framework and helpers are signed with the existing Developer ID identity. The notarized, stapled .app is archived separately from the DMG for Sparkle. On the first release, the build creates an app-specific EdDSA key in the login Keychain using Sparkle's generate_keys tool; the public key is pinned in .error-release/sparkle/public-key.txt and embedded in the app. Approve the requested Keychain access if macOS prompts. Back up the Sparkle key securely using Sparkle's documented tools; never commit or package the private key. Subsequent builds refuse to replace a missing or changed signing key.

The public appcast lives at https://github.com/sylwesterdigital/error-music-visualizer/releases/latest/download/appcast.xml. This requires public releases; the watcher refuses a private repository rather than changing its visibility or embedding GitHub credentials. Every Sparkle-enabled release uploads an immutable versioned update ZIP, a signed appcast with embedded notes, public signing metadata and eligible delta archives along with the DMG and checksum. From the second Sparkle release onward, the exact preceding published ZIP is retrieved and verified for delta generation. Sparkle can fall back to a full update when no suitable delta exists. The feed is verified by Sparkle's signing tool before publication and checked at the public latest URL after publication. Do not manually edit or overwrite a signed feed or publish an unrelated release as latest.

Install the notarized DMG once to make the updater available (versions 0.1.3 and later include Sparkle, starting with the successfully published 0.1.4 build). Thereafter use Error → Check for Updates… or automatic checks (six-hour default). Install/relaunch requires approval and is postponed while the app is busy. Keep a saved project before installing updates. Debug and ad-hoc development builds intentionally omit Sparkle.

See [Sparkle distribution and signing](https://sparkle-project.org/documentation/) and [publishing updates](https://sparkle-project.org/documentation/publishing/).

## Pipeline and safety

1. Waits for a stable ZIP; checks semantic version, filename, repository, bundle ID, build number, complete manifest, SHA-256 for every member, path safety and shell syntax. Drop only source ZIPs you trust: checksums establish integrity, not authorship.
2. Checks for a clean local `main`, expected Git origin, and remote branch/tag conflicts. Existing unmanaged files are not overwritten. A GitHub-generated empty README heading is allowed for the first release.
3. Builds in a private staging directory with Xcode. The universal executable contains Apple Silicon and Intel slices. Before release, a native smoke test compiles all Metal pipelines and renders an MP4 with a silent AAC test track.
4. Signs the application with Developer ID and hardened runtime, then submits to Apple, staples and validates the application. Creates a drag-to-Applications DMG, signs, notarizes, staples and verifies the disk image. Generates a SHA-256 checksum after stapling. Notarization must return Accepted for both artifacts.
5. Only after these checks, applies the source update and commits the exact manifest to `main`. Pushes source and annotated version tag atomically, without force. Creates a GitHub draft release, uploads the DMG, checksum, signed update ZIP, appcast and any deltas, verifies assets, then publishes it. The DMG is not stored in regular Git history.
6. Copies the installable DMG and checksum into `dist/` and Sparkle assets into `dist/vX.Y.Z/`, archives the successful input ZIP in `updates/processed/`, and restarts the watcher if the release contains an updated watcher script.

The watcher stores logs, per-version staging, notarization responses, transaction journals and optional dSYM archives in `.error-release/`. The local Git exclude file ignores this directory, incoming ZIPs and `dist/`. Failed ZIPs remain in `updates/`; the queue stops at a failed version to avoid passing a failed release. After fixing an issue:

```zsh
./watch-updates.sh --status
./watch-updates.sh --once --retry
```

Stop the foreground watcher or remove the LaunchAgent before running a retry in another process. A retry resumes the same transaction: it will not overwrite a published release or force-push. If GitHub reports a branch or tag conflict, inspect and resolve it manually. A failed Git commit may leave the validated release staged in the working tree; the journal allows the same ZIP to resume. Always keep the failed ZIP and job directory until resolution. For notarization errors see the job's `artifacts/build.log` and `notary-*.json.details.json`. No credentials are included in releases.

## Studio visual sources

Open Studio with the camera already active or enable it through Perform / Inputs. If the microphone was active, Studio stops the separate microphone session and uses the linked music. Select Procedural only, Video file or Webcam / takes in the visual-source selector. **Source** opens a movie picker from the timeline; the input tab also provides this picker. A project uses one linked movie file (relinking replaces the visual file across its source-file intervals). Video file playback is synchronized to project time, loops by default, and with loop disabled holds the last frame. Source video audio is never mixed into the music.

Source, warp, shader overlay, warp amount, mirror, visual blend and file looping are automation lanes. Normal and warped footage blend with the procedural effect using Visual blend. Overlay is a screen composite of the organic shader over either normal or warped footage. All sources pass through the same colour, geometry, halftone and post-FX pipeline. The original procedural field is unchanged.

Start camera, select Webcam / takes, arm and play the loaded music to capture a raw camera take (H.264 MOV, up to approximately 30 fps, source camera resolution). Pause, disarm, switch source, stop playback or loop to finalize the current take. During unarmed playback and export, saved camera takes are decoded by timeline timestamp; the latest take wins at overlapping positions. Camera-source intervals without a captured take render procedurally. Paused webcam audition does not record. Recording a fresh armed pass while the camera is enabled creates a new take. Turn off the webcam to edit shaders over existing footage without making a new take. The timeline shows linked-video intervals, recorded camera takes and the in-progress take. The camera takes are retained under the application's Application Support/Error/Video Takes directory. Project JSON contains paths and time ranges; keep or copy the media separately. No automatic deletion of shared media or camera permissions on project load.

Movie decoding uses AVAssetReader with a latest-request worker for preview and a separate timestamp-driven reader for offline export. Rotated movie tracks use a video composition. The Mac-native release smoke test renders a tiny synthetic video, decodes it, creates a raw camera take without hardware or permission, round-trips project JSON, and exports a project with the source switches and linked soundtrack. Real camera capture, performance and the camera device UI require validation on a Mac.

## PNG snapshots

Press **⌘⇧S** from any Error window, or click **Snapshot** in the attached output controls / **PNG** in the detached Live UI header. The Capture menu and the Export page expose Snapshot Settings (⌘⌥S). Choose the current output's actual pixel dimensions, a resolution preset (including portrait, square and 8K), or enter exact width and height from 1 to 8192 px. First capture prompts for a destination; keep Remember Folder enabled for subsequent one-click saves, or disable it to ask every time. A date/time, dimensions and unique suffix identify each PNG.

The native-size option reads the retained final Metal composite, not a macOS window screenshot. Custom size evaluates the last frame's frozen time, transition, source texture, liquid state, audio bands and FX in a separate renderer at the selected resolution. No bitmap enlargement, UI chrome, audio timeline movement, or preset mutation. When a feedback effect is active, the existing prior-frame history is sampled at the new size; raster input resolution and pixel-based settings still affect appearance, and a different aspect ratio changes the composition. PNGs are opaque sRGB and use lossless encoding. Only one capture is saved at a time; snapshots are disabled during video export. The preview uses a retained GPU presentation texture and one GPU copy to the drawable (no per-frame CPU capture). Large images and history effects depend on available GPU memory.

## Xcode and development builds

Open `app/Error.xcodeproj`, choose the shared Error scheme and run. The app is built from Swift/AppKit + MetalKit + AVFoundation; it requires no wrapper script or compiler at runtime. The Info.plist includes the camera and microphone permission purpose strings. Debug uses an ad-hoc signature for local use; releases are Developer ID signed outside Xcode by the release script.

Local development app (no notarization, not for distribution):

```zsh
./app/scripts/build-release.sh --development --output "$PWD/dist/development"
```

The Live UI displays export progress in a fixed header strip on every tab, even when the output preview is paused. A floating timeline has its own synchronized progress strip; a docked timeline shares the Live UI header. Finalizing includes completion of the movie container (and muxing for live microphone capture). Completion or failure remains visible until dismissed. Play/Pause is green and Record is red, with distinct Armed and Recording states.

Open Studio and click **Video…** (or use **Export video…** in Live UI). In the export dialog choose a resolution preset or exact width and height, frame rate (1–120 fps), duration (full timeline/audio or custom), and video codec. H.264 and HEVC output MP4; Apple ProRes 422 and 422 HQ output MOV. Automatic uses H.264 through 4096-pixel edges and HEVC for larger dimensions. MP4 quality presets choose a target bitrate scaled to resolution and frame rate, or select custom bitrate in Mb/s. The dialog estimates final size including typical AAC/container overhead and recommends working space with a safety margin. The estimate is not a fixed limit; variable-bitrate encoders can produce larger or smaller files. ProRes uses codec-managed compression. Actual encoder support depends on the Mac, and unsupported configurations report errors. For linked music, only a small staged AAC soundtrack is encoded up front. The native writer appends compressed AAC alongside GPU-rendered video directly into one staged movie on the selected volume. There is no duplicate full-size video during finalization; the completed movie is moved into place only after successful encoding. Live microphone export still stages PCM and muxes a second movie after capture. The destination disk is checked before rendering and during export, and low estimated capacity can be overridden unless below the minimum safety threshold. The error reports available space at failure and estimated working storage. Network fast-start optimization is disabled to avoid extra relocation workspace; the completed movie remains playable. Rendering begins at timeline zero; custom duration changes the exported clip length without modifying the project. Audio input formats must be supported by macOS. POC procedural shaders, geometry, FX and automation are retained. Seek-dependent temporal simulation remains approximate as in v34.

Native distribution target: macOS 13 or later, universal arm64/x86_64. The application identifier is `com.sylwesterdigital.error`. Settle a different Developer ID identifier **before the first release** if needed, then update the project, manifest builder and watcher together. This release is for direct DMG distribution, not the Mac App Store. Sandbox is not enabled; hardened runtime is enabled with camera/audio-input entitlements.

## Preparing later update ZIPs

Change `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `app/Version.xcconfig` (both must increase appropriately), update `app/RELEASE_NOTES.md`, and change the source. Package from a clean source tree:

```zsh
python3 app/scripts/package-update.py --output "$HOME/Downloads"
```

The generated manifest records all source checksums and executable paths. The versioned ZIP contains the watcher as well, so future watcher updates travel with application updates. Copy the resulting ZIP into `updates/`. Release source and original ZIP contain no developer credentials.

## Distribution status

Version 0.1.10 renders directly at display backing resolution, bypasses unrequested bass-driven pixelation and includes lossless PNG snapshots while retaining single-movie export for linked soundtracks, destination storage estimates, detached controls, music-synchronized visual sources and Sparkle distribution. The first real upgrade requires a subsequent published release. ZIP validation, shell syntax and isolated Git source transaction tests can be run without macOS. Native Xcode compilation, Metal execution, Developer ID signing, Gatekeeper and actual GitHub publishing require your Mac and account; the watcher will not publish if these validations fail.
