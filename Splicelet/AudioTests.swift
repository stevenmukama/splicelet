#if DEBUG
  import AVFoundation
  import SwiftUI
  extension Studio {
    @MainActor func audioTests(_ p: Project, _ log: (String) -> Void) async throws {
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
      await test.analyze(a, mode: "Duck")
      guard !test.lanes[1].keys.isEmpty else { throw failure("Ducking") }
      try q.save()
      log("Checking M4A and automation")
      var mix = q
      mix.sounds = [a]
      let e = try await Edit.make(mix, 540)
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
        "PASS Beat Studio, waveform editing, cache, precision trim, range cut, undo, paste, crossfade, duck, M4A, EQ, pitch, speed, reverse, gate and normalize"
      )
    }
  }
#endif
