# Splicelet

A native iPhone video editor built with SwiftUI, AVFoundation, Core Image and Speech.

- Trim, split and arrange video clips and photos. Adjust framing, speed, filters and titles.
- Edit original sound, music and voiceovers on a multitrack timeline with waveforms, fades, effects and volume keyframes.
- Generate and correct timed captions with optional word highlighting.
- Save drafts locally and export MP4 video or an M4A audio mix.

## Animate titles and time lyrics

In **Text**, type a title and choose **Fade**, **Rise**, **Pop** or **Slide**. Adjust the motion duration and use the adjacent play button to review the title. The animation shortens automatically for brief titles. **Still** restores static text.

In **Captions**, generate a transcript or choose **Type a caption**. With an existing transcript, move the playhead into a gap and tap **+** to add a line. Open **Caption style** to pick the font, accent, dark background, size and position for all lines.

- **Line** displays the whole phrase with optional highlighting of the current word.
- **Karaoke** colors each word as it starts and keeps earlier words highlighted.
- **Reveal** shows words in sequence without moving the text already on screen.
- **One word** centers the current word on its own.

Tap a line to seek or its pencil to edit. Adjust the start and end with sliders or 50 ms steps. **Start tap sync** plays a short lead-in. Tap the displayed word as it begins, repeat through the line, then save. Clear incomplete taps to go back to automatic spacing. Changing a line’s word count redistributes timing unless you record taps. Caption times are tied to the project, so check them after moving music or changing video speed.

## Add sound from another video

Move the playhead to the desired start time. In **Audio**, tap **+ Audio → Extract from video** and choose a video in Photos. For files stored elsewhere, choose **Audio or video from Files**. The editor saves a separate audio track in your draft and selects it for trimming. Your original video and its sound stay in place.

The track fits the remaining timeline. Within the last tenth of a second, it starts at the beginning instead. Importing clears Solo so you can hear the new track. If a video has no audio track, the whole selection is skipped and the draft stays unchanged.

## Edit the audio timeline

Tap a clip to select it. In **Trim**, drag the clip to move it or drag either end to trim. The readout shows the edge time and clip duration. When zoomed in, hold a drag near the screen edge to scroll. Select **In** or **Out** and tap the ear to hear up to 0.85 seconds of the mix inside that boundary.

Double-tap a clip to expand the editor and open **Volume**. On the selected waveform, tap to insert a keyframe at the current level. Drag a dot horizontally for timing or vertically for level. Drag away from the dots to adjust clip volume. Drag the white arrows for fades. Use the sliders for fine adjustments. Red bars mark estimated peaks near full scale on a single clip. They do not measure clipping in the complete mix.

Drag the ruler or video strip right to move the playhead forward and left to move it back. At 1× the whole project stays visible. Pinch to zoom, swipe with two fingers to pan a zoomed timeline, or double-tap the ruler to fit the project. The layout menu beside zoom changes row height. Drag the up/down arrows in a selected clip header to reorder visible rows for the current editing session. Long-press a clip to choose its color, copy, solo or lock it. Colors and height are local display preferences.

## Beat Studio

Select a music waveform and open **Audio → Beats**. **Detect** analyzes the selected sound locally. Raise sensitivity to find quieter hits, then run Detect again. Gold ticks show strong and secondary attacks. BPM is an estimate, especially for vocals, syncopated rhythms or changing tempos. Tap **Mark** during playback to place your own beats. Open the sliders button to adjust markers in 10 ms steps, delete them or rebuild a fixed BPM grid anchored to a selected beat. Each draft remembers one reference track.

With beat snapping enabled, drag the gold handle between video clips onto a beat to preview that cut. Audio edges and the video trim sliders can snap to beats too. To retime multiple clips, use **Sync**, pick a continuous range, then choose Fast (1 beat), Dynamic (2), Smooth (4), Cinematic (8) or Custom. Choose Cut, Dissolve, Zoom, Fade or Flash. Flash includes bright pulses.

**Preview sync** uses a separate player. Applying sync changes playback speeds and replaces transitions inside the selection. It keeps the source ranges and overall duration. Linked clip audio follows clip speed, except when that sound supplies the beat map, in which case it becomes an independent track. Review caption timing against the new cuts. Cancel leaves the draft untouched. Apply adds one step to the editor’s undo history.

## Fine-tune the mix

Open **Audio** and choose a waveform. Tap **Preview mix** in a tool, switch between **Before** and **After** to hear the same section, then apply from **After** or cancel. Each applied change takes one undo step. Existing projects keep their original linear curves until you select a new shape.

- **Effects → Noise reduction** softens rumble and quiet background noise. Strong settings can also soften quiet syllables.
- **Effects → Enhance voice** offers Natural, Studio, Warm and Clear with adjustable strength. These two effects render a separate audio file from the selected range and leave the original media intact.
- **Volume → Duck** follows the selected foreground clip’s level. Adjust sensitivity, reduction, attack and release. Loud non-speech sounds can also trigger it. New ducking replaces earlier ducking on affected clips and preserves manual volume points. Select a background clip to remove ducking.
- **Volume → Balance** uses gated RMS levels and peak headroom to adjust unlocked audible tracks. It leaves fades and volume points intact.
- **Volume → Crossfade** overlaps the next clip by up to five seconds or half the shorter clip. Choose linear, smooth, equal power or exponential curves.
- **Volume → Curves** changes interpolation between volume points. Copy points and paste them to fit another clip’s duration.
- The stereo meter above the timeline follows preview playback. Tap it for a peak reading in dB. Red indicates levels near digital full scale.

## Arrange audio

Open **Audio**, tap **Arrange** beside the snap icon, then tap waveforms to select them. You can also long-press a waveform and choose **Select**. Drag a selection or group together. The toolbar offers copy, paste at the playhead, duplicate, group, mute and delete.

Tap **Arrange** for more controls.

- Set a start time in seconds, nudge by 1, 10 or 100 ms, align starts or ends, distribute clips or close the first or all gaps in the selection. Gap closing preserves overlaps.
- Set the selection’s volume and color, or lock entire clips, positions or volumes. Select one track to replace its sound from an audio or video file. Replacement keeps the existing start, name and compatible fades and volume automation. A shorter source shortens the clip.
- Repeat one clip a chosen number of times or fill to the end, trimming the final copy. Optional crossfades overlap by up to 250 ms. The limit is 256 additional copies per edit.
- Tap a group name to select its members. Rename, lock, mute or collapse groups. Hidden tracks and collapsed groups still play. Track visibility, order, zoom and playhead are remembered locally per project.

Ripple delete defaults to off. When enabled, deleting clips or cutting out a section moves later independent audio left. Overlapping deleted spans count once. Position locks and linked video audio stay in place. Editing linked sound independently can detach it from the video. Original media files stay intact.

Preview timing changes, repeats, replacements and selection deletions before applying. Each applied arrangement is one undo step.

## Run in Xcode

Open `Splicelet.xcodeproj` in Xcode 26 or later. Choose the Splicelet scheme and an iPhone simulator, then press Run. Tap **Try demo** to explore the editor.

The app targets iOS 17 and later. Automatic captions require iOS 26 and a supported language. Apple may download a speech model on first use.

For a physical device, select your own development team and a unique bundle identifier under Signing & Capabilities. You can also set `DEVELOPMENT_TEAM` in an untracked `LocalSigning.xcconfig` at the project root.

## Simulator checks

Run `./sim.sh`, `./test-audio.sh` or `./test-captions.sh` from the project directory. Each script accepts a simulator name and defaults to iPhone 16e.
