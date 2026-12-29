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

3. Put **ERROR_MUSIC_VISUALIZER_RELEASE_v0.1.2.zip** into the repository's `updates/` folder (created by configure). Start:

   ```zsh
   ./watch-updates.sh
   ```

   For a single build and publish, use `./watch-updates.sh --once`. To keep it running after login, opt in with `./watch-updates.sh --install-agent`. Remove it with `--uninstall-agent`. Do not run a second foreground watcher at the same time. Run the LaunchAgent as your login user so it has access to the signing Keychain, Metal device and GitHub authentication.

The watcher won't build on Ubuntu. It performs no web deployment or SSH to the Ubuntu server.

## Upgrading from the failed 0.1.0 build

If Xcode succeeded and the architecture check reported an unknown architecture for the executable path, move the failed 0.1.0 ZIP out of the incoming queue before starting the watcher. Keep the existing watcher, Keychain profile, local settings, logs and failed job. The watcher processes ZIPs in version order and stops at the first failed ZIP. Run the corrected 0.1.2 build with `./watch-updates.sh --once` after placing the new ZIP in `updates/`.

## Pipeline and safety

1. Waits for a stable ZIP; checks semantic version, filename, repository, bundle ID, build number, complete manifest, SHA-256 for every member, path safety and shell syntax. Drop only source ZIPs you trust: checksums establish integrity, not authorship.
2. Checks for a clean local `main`, expected Git origin, and remote branch/tag conflicts. Existing unmanaged files are not overwritten. A GitHub-generated empty README heading is allowed for the first release.
3. Builds in a private staging directory with Xcode. The universal executable contains Apple Silicon and Intel slices. Before release, a native smoke test compiles all Metal pipelines and renders an MP4 with a silent AAC test track.
4. Signs the application with Developer ID and hardened runtime, then submits to Apple, staples and validates the application. Creates a drag-to-Applications DMG, signs, notarizes, staples and verifies the disk image. Generates a SHA-256 checksum after stapling. Notarization must return Accepted for both artifacts.
5. Only after these checks, applies the source update and commits the exact manifest to `main`. Pushes source and annotated version tag atomically, without force. Creates a GitHub draft release, uploads the DMG and checksum, verifies assets, then publishes it. The DMG is not stored in regular Git history.
6. Copies the installable DMG and checksum into `dist/`, archives the successful input ZIP in `updates/processed/`, and restarts the watcher if the release contains an updated watcher script.

The watcher stores logs, per-version staging, notarization responses, transaction journals and optional dSYM archives in `.error-release/`. The local Git exclude file ignores this directory, incoming ZIPs and `dist/`. Failed ZIPs remain in `updates/`; the queue stops at a failed version to avoid passing a failed release. After fixing an issue:

```zsh
./watch-updates.sh --status
./watch-updates.sh --once --retry
```

Stop the foreground watcher or remove the LaunchAgent before running a retry in another process. A retry resumes the same transaction: it will not overwrite a published release or force-push. If GitHub reports a branch or tag conflict, inspect and resolve it manually. A failed Git commit may leave the validated release staged in the working tree; the journal allows the same ZIP to resume. Always keep the failed ZIP and job directory until resolution. For notarization errors see the job's `artifacts/build.log` and `notary-*.json.details.json`. No credentials are included in releases.

## Xcode and development builds

Open `app/Error.xcodeproj`, choose the shared Error scheme and run. The app is built from Swift/AppKit + MetalKit + AVFoundation; it requires no wrapper script or compiler at runtime. The Info.plist includes the camera and microphone permission purpose strings. Debug uses an ad-hoc signature for local use; releases are Developer ID signed outside Xcode by the release script.

Local development app (no notarization, not for distribution):

```zsh
./app/scripts/build-release.sh --development --output "$PWD/dist/development"
```

Open Studio and click **Video…** (or use **Export video…** in Live UI). In the export dialog choose a resolution preset or exact width and height, frame rate (1–120 fps), duration (full timeline/audio or custom), and video codec. H.264 and HEVC output MP4; Apple ProRes 422 and 422 HQ output MOV. Automatic uses H.264 through 4096-pixel edges and HEVC for larger dimensions. MP4 quality presets choose a target bitrate scaled to resolution and frame rate, or select custom bitrate in Mb/s. The video-only size estimate excludes audio/container overhead and actual file size varies. ProRes uses codec-managed compression. Actual encoder support depends on the Mac, and unsupported configurations report errors. Audio is encoded to AAC and muxed without re-encoding the rendered video. Rendering begins at timeline zero; custom duration changes the exported clip length without modifying the project. Audio input formats must be supported by macOS. POC procedural shaders, geometry, FX and automation are retained. Seek-dependent temporal simulation remains approximate as in v34.

Native distribution target: macOS 13 or later, universal arm64/x86_64. The application identifier is `com.sylwesterdigital.error`. Settle a different Developer ID identifier **before the first release** if needed, then update the project, manifest builder and watcher together. This release is for direct DMG distribution, not the Mac App Store. Sandbox is not enabled; hardened runtime is enabled with camera/audio-input entitlements.

## Preparing later update ZIPs

Change `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `app/Version.xcconfig` (both must increase appropriately), update `app/RELEASE_NOTES.md`, and change the source. Package from a clean source tree:

```zsh
python3 app/scripts/package-update.py --output "$HOME/Downloads"
```

The generated manifest records all source checksums and executable paths. The versioned ZIP contains the watcher as well, so future watcher updates travel with application updates. Copy the resulting ZIP into `updates/`. Release source and original ZIP contain no developer credentials.

## Distribution status

Version 0.1.2 is the first native conversion of the v34 POC. ZIP validation, shell syntax and isolated Git source transaction tests can be run without macOS. Native Xcode compilation, Metal execution, Developer ID signing, Gatekeeper and actual GitHub publishing require your Mac and account; the watcher will not publish if these validations fail.
