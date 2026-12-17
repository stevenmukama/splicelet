# Splicelet

A native iPhone video editor built with SwiftUI, AVFoundation, Core Image and Speech.

- Trim, split and arrange video clips and photos. Adjust framing, speed, filters and titles.
- Edit original sound, music and voiceovers on a multitrack timeline with waveforms, fades, effects and volume keyframes.
- Generate and correct timed captions with optional word highlighting.
- Save drafts locally and export MP4 video or an M4A audio mix.

## Add sound from another video

Move the playhead to the desired start time. In **Audio**, tap **+ Audio → Extract from video** and choose a video in Photos. For files stored elsewhere, choose **Audio or video from Files**. The editor saves a separate audio track in your draft and selects it for trimming. Your original video and its sound stay in place.

The track fits the remaining timeline. Within the last tenth of a second, it starts at the beginning instead. Importing clears Solo so you can hear the new track. If a video has no audio track, the whole selection is skipped and the draft stays unchanged.

## Edit the audio timeline

Tap a clip to select it. In **Trim**, drag the clip to move it or drag either end to trim. The readout shows the edge time and clip duration. When zoomed in, hold a drag near the screen edge to scroll. Select **In** or **Out** and tap the ear to hear up to 0.85 seconds of the mix inside that boundary.

Double-tap a clip to expand the editor and open **Volume**. On the selected waveform, tap to insert a keyframe at the current level. Drag a dot horizontally for timing or vertically for level. Drag away from the dots to adjust clip volume. Drag the white arrows for fades. Use the sliders for fine adjustments. Red bars mark estimated peaks near full scale on a single clip. They do not measure clipping in the complete mix.

Pinch to zoom, swipe with two fingers to navigate, or double-tap the ruler to fit the project. The layout menu beside zoom changes row height. Drag the up/down arrows in a selected clip header to reorder visible rows for the current editing session. Long-press a clip to choose its color, copy, solo or lock it. Colors and height are local display preferences.

## Run in Xcode

Open `Splicelet.xcodeproj` in Xcode 26 or later. Choose the Splicelet scheme and an iPhone simulator, then press Run. Tap **Try demo** to explore the editor.

The app targets iOS 17 and later. Automatic captions require iOS 26 and a supported language. Apple may download a speech model on first use.

For a physical device, select your own development team and a unique bundle identifier under Signing & Capabilities. You can also set `DEVELOPMENT_TEAM` in an untracked `LocalSigning.xcconfig` at the project root.

## Simulator checks

Run `./sim.sh`, `./test-audio.sh` or `./test-captions.sh` from the project directory. Each script accepts a simulator name and defaults to iPhone 16e.
