# Splicelet

A native iPhone video editor built with SwiftUI, AVFoundation, Core Image and Speech.

- Trim, split and arrange video clips and photos. Adjust framing, speed, filters and titles.
- Edit original sound, music and voiceovers on a multitrack timeline with waveforms, fades, effects and volume keyframes.
- Generate and correct timed captions with optional word highlighting.
- Save drafts locally and export MP4 video or an M4A audio mix.

## Run in Xcode

Open `Splicelet.xcodeproj` in Xcode 26 or later. Choose the Splicelet scheme and an iPhone simulator, then press Run. Tap **Try demo** to explore the editor.

The app targets iOS 17 and later. Automatic captions require iOS 26 and a supported language. Apple may download a speech model on first use.

For a physical device, select your own development team and a unique bundle identifier under Signing & Capabilities. You can also set `DEVELOPMENT_TEAM` in an untracked `LocalSigning.xcconfig` at the project root.

## Simulator checks

Run `./sim.sh`, `./test-audio.sh` or `./test-captions.sh` from the project directory. Each script accepts a simulator name and defaults to iPhone 16e.
