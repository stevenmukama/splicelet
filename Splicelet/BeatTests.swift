#if DEBUG
  import SwiftUI
  import AVFoundation

  extension Studio {
    @MainActor func beatTests(_ original: Project) async throws {
      let url = original.folder.appendingPathComponent("beat-test.caf")
      let rate = 44100
      do {
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
        let output = try AVAudioFile(forWriting: url, settings: format.settings)
        let buffer = AVAudioPCMBuffer(
          pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 4))!
        buffer.frameLength = buffer.frameCapacity
        for i in 0..<(rate * 4) {
          let phase = i % (rate / 2)
          let level = (i / (rate / 2)) % 4 == 0 ? 0.8 : 0.18
          let value = level * exp(-Double(phase) / 450) * sin(Double(phase) * 0.1)
          buffer.floatChannelData![0][i] = Float(value)
        }
        try output.write(from: buffer)
      }
      let song = Sound(file: url.lastPathComponent, name: "Pulse", length: 4, duration: 4)
      let map = try await BeatEngine.detect(url, sound: song, sensitivity: 0.62)
      guard map.beats.count == 8, abs((map.bpm ?? 0) - 120) < 2 else {
        throw failure("Beat detection: \(map.beats.count), \(map.bpm ?? 0) BPM")
      }
      var q = original
      q.sounds = [song]
      let s = Session(q)
      s.storeBeats(map)
      s.editBeat(song, index: 2, to: 1.1)
      guard s.nearestBeat(1.09, tolerance: 0.03) == 1.1 else { throw failure("Move beat") }
      s.snapBeats = false
      guard s.nearestBeat(1.09, tolerance: 0.03) == nil else { throw failure("Beat snap disabled") }
      s.editBeat(song, index: 2, to: nil)
      guard s.beats.count == 7 else { throw failure("Delete beat") }
      s.editBeat(song, index: nil, to: 1)
      guard s.beats.count == 8 else { throw failure("Mark beat") }
      let trimmed = song.trimmed(true, to: 0.75, limit: 4)
      guard map.visible(trimmed, limit: 4).count == 6 else { throw failure("Trimmed markers") }
      let grid = BeatEngine.grid(song, bpm: 120, anchor: 0)
      s.storeBeats(grid)
      let before = s.p
      let disk = try Data(contentsOf: q.json)
      var sequence = before
      sequence.clips = (0..<5).map { _ in Clip(file: "test", length: 1, end: 1) }
      let part = try sequence.synced(1...3, beats: s.beats, every: 2, style: .zoom, music: song)
      guard part.clips.first == sequence.clips.first, part.clips.last == sequence.clips.last,
        abs(part.offset(4) - 4) < 0.004, abs(part.offset(2) + part.overlap(2) / 2 - 2) < 0.005,
        abs(part.offset(3) + part.overlap(3) / 2 - 3) < 0.005
      else { throw failure("Partial beat sync") }
      var candidate = before
      for style in BeatTransition.allCases {
        candidate = try before.synced(0...1, beats: s.beats, every: 1, style: style, music: song)
        let center = candidate.offset(1) + candidate.overlap(1) / 2
        guard candidate.sounds == before.sounds, abs(candidate.duration - before.duration) < 0.004,
          candidate.clips[0].transition == style,
          s.beats.contains(where: { abs($0.time - center) < 0.005 })
        else { throw failure("Sync accuracy: " + style.rawValue) }
        let edit = try await Edit.make(candidate, 320)
        let generator = AVAssetImageGenerator(asset: edit.asset)
        generator.videoComposition = edit.video
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        _ = try await generator.image(at: time(center))
      }
      guard s.p == before, try Data(contentsOf: q.json) == disk else {
        throw failure("Preview modified draft")
      }
      try s.applySync(candidate, original: before)
      let saved = try JSONDecoder().decode(Project.self, from: Data(contentsOf: q.json))
      guard saved.clips == candidate.clips, saved.beatMap == grid else {
        throw failure("Sync persistence")
      }
      s.undo()
      guard s.p.clips == before.clips, s.p.sounds == before.sounds else {
        throw failure("Sync undo")
      }
      s.redo()
      guard s.p.clips == candidate.clips else { throw failure("Sync redo") }
      s.rebuild?.cancel()
      try original.save()
    }
  }
#endif
