#if DEBUG
  import AVFoundation
  import SwiftUI
  extension Studio {
    @MainActor func audioTests(_ p: Project, _ log: (String) -> Void) async throws {
      let full = TimelineWindow(duration: 12, zoom: 1, width: 360, position: 6, preferred: nil)
      let close = TimelineWindow(duration: 12, zoom: 4, width: 360, position: 6, preferred: nil)
      guard full.origin == 0, full.scrub(from: 6, pixels: 60) == 8,
        full.scrub(from: 6, pixels: -60) == 4,
        full.scrub(from: 0, pixels: -30) == 0, full.scrub(from: 11, pixels: 90) == 12,
        close.scrub(from: 6, pixels: 60) == 6.5, close.scrub(from: 6, pixels: -60) == 5.5,
        close.visibleStart(at: 6.5) == close.origin, close.visibleStart(at: 8) == 5,
        close.visibleStart(at: 4) == 4
      else { throw failure("Playhead drag direction or viewport") }
      var q = p
      log("Testing Beat Studio")
      try await beatTests(p)
      let url = p.folder.appendingPathComponent("pulse.caf")
      do {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let out = try AVAudioFile(forWriting: url, settings: fmt.settings)
        let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 44100 * 4)!
        buf.frameLength = 44100 * 4
        for i in 0..<Int(buf.frameLength) {
          let t = Double(i) / 44100
          let level = 0.15 + 0.19 * abs(sin(t * 9)) + 0.22 * abs(sin(t * 31))
          buf.floatChannelData![0][i] = Float(level * sin(2 * Double.pi * 440 * t))
        }
        try out.write(from: buf)
      }
      var a = Sound(
        file: "pulse.caf", name: "Studio vocal", length: 4, at: 0, duration: 3.9, volume: 1,
        fadeIn: 0.25, fadeOut: 0.4)
      var draft = p
      draft.sounds = [0.0, 1, 2].map {
        Sound(file: a.file, name: "Test", length: 4, at: $0, duration: 0.5)
      }
      let legacy = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(draft))
      guard legacy == draft, legacy.rippleAudio == nil, legacy.audioGroups == nil else {
        throw failure("Legacy draft")
      }
      let editor = Session(draft)
      let pair = Array(draft.sounds.prefix(2))
      let history = Session(draft)
      history.soloID = pair[0].id
      history.selectedSound = pair[0].id
      history.deleteSound(pair[0])
      guard history.soloID == nil, history.selectedSound == nil else {
        throw failure("Deleted solo remained active")
      }
      history.undo()
      var adjusted = pair[0]
      adjusted.volume = 0.1
      history.commit(adjusted, merge: true)
      history.undo()
      adjusted.volume = 0.8
      history.commit(adjusted, merge: true)
      history.undo()
      guard history.p.sounds == draft.sounds else { throw failure("Lost slider undo after undo") }
      history.rebuild?.cancel()
      let grouped = try editor.arrange(.group, pair)
      guard grouped.audioGroups?.count == 1, grouped.sounds[0].groupID == grouped.sounds[1].groupID
      else { throw failure("Group") }
      editor.p = grouped
      let moved = try editor.arrange(.move(0.25), editor.moving(grouped.sounds[0]))
      guard moved.sounds.map(\.at) == [0.25, 1.25, 2] else { throw failure("Move group") }
      editor.p.audioGroups?[0].locked = true
      guard (try? editor.arrange(.delete, editor.lanes)) == nil else { throw failure("Group lock") }
      editor.p = draft
      let duplicate = try editor.arrange(.duplicate, pair)
      guard duplicate.sounds.map(\.at) == [0, 1, 2, 1.5, 2.5] else {
        throw failure("Duplicate selection")
      }
      let closed = try editor.arrange(.closeGaps(firstOnly: false), editor.lanes)
      guard closed.sounds.map(\.at) == [0, 0.5, 1] else { throw failure("Close gaps") }
      var replacementSource = draft.sounds[1]
      replacementSource.start = 0.5
      replacementSource.keys = [.init(x: 0.6, level: 0.2)]
      replacementSource.hue = 0.3
      editor.p.sounds[1] = replacementSource
      let replaced = try editor.arrange(.replace(a), [replacementSource]).sounds[1]
      guard replaced.id == replacementSource.id, replaced.at == 1, replaced.start == 0,
        replaced.hue == replacementSource.hue, replaced.keys.count == 3,
        abs(replaced.keys[1].x - 0.1) < 0.001
      else { throw failure("Replace trimmed audio") }
      editor.p = draft
      editor.p.rippleAudio = true
      editor.p.sounds[1].at = 0.25
      let overlap = try editor.arrange(.delete, Array(editor.lanes.prefix(2)))
      guard overlap.sounds.map(\.at) == [1.25] else { throw failure("Overlap ripple") }
      editor.p.sounds = draft.sounds
      let ripple = try editor.arrange(.delete, pair)
      guard ripple.sounds.map(\.at) == [1] else { throw failure("Ripple delete") }
      editor.apply(ripple, 0, jump: false)
      editor.undo()
      guard editor.p.sounds == draft.sounds else { throw failure("Undo arrangement") }
      let repeated = try editor.arrange(.loop(nil, 0.1), [pair[0]])
      guard let tail = repeated.sounds.last, abs(tail.end - draft.duration) < 0.001,
        tail.fadeIn == 0.1
      else { throw failure("Loop to end") }
      a.keys = [
        GainPoint(x: 0.5, level: 1), GainPoint(x: 1.1, level: 0.2), GainPoint(x: 1.7, level: 0.9),
      ]
      var b = Sound(
        file: "pulse.caf", name: "Backing track", length: 4, at: 0.85, duration: 2.7, volume: 0.45)
      b.fadeIn = 0.3
      q.sounds = [a, b]
      try q.save()
      current = q
      log("Checking trim and cuts")
      let take = a.trimmed(true, to: 0.01, limit: 4).trimmed(false, to: 3.87, limit: 4)
      guard abs(take.start - 0.01) < 0.0001, abs(take.duration - 3.86) < 0.0001 else {
        throw failure("Trim precision")
      }
      let test = Session(q)
      let before = test.p
      let shifted = a.editingPoint(1, local: 1.3, level: 0.66)
      let limited = shifted.editingPoint(1, local: 3, level: 1.5)
      let cropped = a.trimmed(true, to: 0.9, limit: 4)
      let inserted = cropped.editingPoint(nil, local: 0.6, level: 0.3)
      let faded = a.settingFade(incoming: true, seconds: 10)
      guard shifted.keys[1] == GainPoint(x: 1.3, level: 0.66),
        limited.keys[1].x < a.keys[2].x, limited.keys[1].level == 1,
        inserted.keys.contains(GainPoint(x: 1.5, level: 0.3)),
        inserted.keys.first == a.keys.first,
        inserted.editingPoint(nil, local: 0.6, level: 1) == inserted,
        abs(faded.fadeIn + faded.fadeOut - a.duration) < 0.0001,
        a.settingFade(incoming: false, seconds: -1).fadeOut == 0,
        before == test.p
      else { throw failure("Direct waveform editing") }
      test.commit(shifted)
      guard test.p.sounds == [shifted, b] else { throw failure("Waveform changed another track") }
      test.undo()
      guard test.p.sounds == before.sounds && test.p.clips == before.clips else {
        throw failure("Waveform undo")
      }
      let decoded = await WaveBank.shared.values(url)
      let cached = await WaveBank.shared.values(url)
      guard decoded == cached, !decoded.isEmpty else { throw failure("Waveform cache") }
      test.cutMiddle(a, from: 0.4, to: 1.1)
      guard test.lanes.count == 3, abs(test.lanes[1].start - 1.1) < 0.0001 else {
        throw failure("Range removal")
      }
      test.undo()
      guard test.lanes == q.sounds else { throw failure("Undo") }
      test.clipboard = a
      test.position = 2
      test.pasteSound()
      guard test.lanes.last?.at == 2 else { throw failure("Paste") }
      test.undo()
      test.crossfade(a)
      guard test.lanes[0].fadeOut == 0.5, test.lanes[1].at == 3.4 else {
        throw failure("Crossfade")
      }
      test.undo()
      let ducked = try await test.ducked(a, settings: DuckSettings())
      guard let duck = ducked.sounds[1].duck, !duck.isEmpty, ducked.sounds[1].keys == b.keys,
        test.p.sounds == q.sounds
      else { throw failure("Ducking") }
      let balanced = try await test.balanced()
      guard balanced.sounds[0].volume < 1, balanced.sounds[0].keys == a.keys else {
        throw failure("Balance")
      }
      let curved = try test.transition(a, seconds: 0.4, curve: .power)
      guard abs(curved.sounds[1].at - 3.5) < 0.001, curved.sounds[1].incoming == .power else {
        throw failure("Power fade")
      }
      var patterned = b.applyingPattern(a)
      patterned.keyCurve = .smooth
      guard patterned.keys.count == 5, abs(patterned.level(patterned.keys[2].x) - 0.2) < 0.001
      else { throw failure("Copy points") }
      let enhanced = try await AudioFiles.process(
        a, folder: q.folder, tone: VoiceStyle.studio.tone(0.7))
      let cleaned = try await AudioFiles.process(a, folder: q.folder, tone: Tone(cleanup: 0.7))
      for item in [enhanced, cleaned] {
        let result = try await MixFrame.scan(item, folder: q.folder)
        guard result.contains(where: { $0.peak > 0.02 }), item.keys == a.keys,
          abs(item.duration - a.duration) < 0.04
        else { throw failure("Voice render") }
      }
      try q.save()
      log("Checking M4A and automation")
      var mix = q
      mix.sounds = [a]
      let e = try await Edit.make(mix, 540)
      let meter = try await MixFrame.read(
        e.asset, mix: e.audio, range: CMTimeRange(start: time(0.5), duration: time(1)))
      guard meter.count == 20, meter.contains(where: { $0.left > 0.01 && $0.right > 0.01 }) else {
        throw failure("Stereo meter")
      }
      let audio = try await AudioFiles.m4a(e.asset, mix: e.audio)
      let data = await waveform(audio)
      let original = await waveform(url)
      let x = Int(1.1 / 3.9 * Double(data.count))
      let y = Int(1.1 / 4.0 * Double(original.count))
      guard data.indices.contains(x), original.indices.contains(y),
        abs(data[x] / original[y] - 0.2) < 0.06
      else { throw failure("Keyframe gain with fades") }
      guard !data.isEmpty else { throw failure("Empty M4A") }
      try files.copyItem(at: audio, to: q.folder.appendingPathComponent("render.m4a"))
      log("Rendering effects")
      let fx = try await AudioFiles.process(
        a, folder: p.folder,
        tone: Tone(
          bass: 2, mid: 3, treble: -2, pitch: 3, rate: 1.5, reverse: true, gate: true,
          normalize: true))
      let samples = await waveform(p.folder.appendingPathComponent(fx.file))
      guard abs(fx.duration - 2.6) < 0.12, (samples.max() ?? 0) > 0.02 else {
        throw failure("FX duration or silence: \(fx.duration)")
      }
      log(
        "PASS voice, noise reduction, ducking, loudness, crossfade curves, stereo meter, keyframe patterns, Beat Studio, waveform editing, cache, precision trim, range cut, undo, paste, crossfade, duck, M4A, EQ, pitch, speed, reverse, gate and normalize"
      )
    }
  }
#endif
