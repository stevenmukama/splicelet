#if DEBUG
  import Speech
  import AVFoundation
  import SwiftUI
  extension Studio {
    @MainActor func speechCheck() async {
      let path = files.temporaryDirectory.appendingPathComponent("speech-check.txt")
      func write(_ message: String) { try? Data(message.utf8).write(to: path, options: .atomic) }
      guard #available(iOS 26.0, *) else { return }
      do {
        write("Checking installed languages")
        let installed =
          SpeechTranscriber.isAvailable
          ? await SpeechTranscriber.installedLocales : await DictationTranscriber.installedLocales
        let available = await LocalSpeech.languages()
        guard let en = installed.first(where: { $0.identifier.hasPrefix("en") }) else {
          write(
            "No installed English model. Supported languages: \(available.count). English supported: \(available.contains{$0.identifier.hasPrefix("en")})"
          )
          return
        }
        let input = files.temporaryDirectory.appendingPathComponent("speech-test.aiff")
        let m4a = try await AudioFiles.m4a(AVURLAsset(url: input))
        defer {
          try? files.removeItem(at: m4a)
          try? files.removeItem(at: input)
        }
        let result = try await LocalSpeech.transcribe(m4a, locale: en, offset: 0) { write($0) }
        write(
          "Recognized \(result.count) timed words: " + result.map { $0.text }.joined(separator: " ")
        )
      } catch { write("Failed: \(error)") }
    }
    @MainActor func captionCheck(_ original: Project, _ log: (String) -> Void) async throws {
      var p = original
      let words = ["Welcome", "to", "the", "video", "editor.", "Testing", "automatic", "captions."]
        .enumerated().map { i, text in
          Spoken(text: text, at: Double(i) * 0.5, end: Double(i) * 0.5 + 0.4)
        }
      let lines = Caption.grouped(words, until: p.duration)
      guard lines.count == 2, lines[1].at == 2.5 else { throw failure("Incorrect grouping") }
      p.captions = Captions(lines: lines)
      try p.save()
      guard
        try JSONDecoder().decode(Project.self, from: Data(contentsOf: p.json)).captions
          == p.captions
      else { throw failure("Caption persistence") }
      let first = lines[0]
      let marks = [0.1, 0.32, 0.72, 1.1, 1.8]
      let take = WordTake(count: 5, start: 0, end: 2.35, taps: marks)
      guard take.times(for: 4, from: 0, to: 2.35).isEmpty,
        take.times(for: 5, from: 0, to: 2.35) == marks,
        take.times(for: 5, from: 1, to: 5.7) == marks.map({ 1 + 2 * $0 })
      else { throw failure("Tap timing after corrections") }
      let tapped = first.timed(text: first.text, from: 0, to: 2.35, marks: marks)
      guard tapped.words.map(\.at) == marks, tapped.end == 2.35, tapped.id == first.id else {
        throw failure("Tap timing")
      }
      let rescaled = tapped.timed(text: "Welcome to a new world", from: 0.25, to: 2.5, marks: [])
      guard abs(rescaled.words[1].at - 0.47) < 0.0001, rescaled.end == 2.5 else {
        throw failure("Rescaled words")
      }
      let rewritten = first.timed(text: "A new line", from: 0, to: 1.5, marks: [])
      guard rewritten.words.map(\.at) == [0, 0.5, 1] else { throw failure("New words") }
      p.captions?.lines[0] = tapped
      p.captions?.accent = .gold
      p.captions?.face = "Rounded"
      p.captions?.placement = 0.87
      p.clips[0].typeStyle.motion = .rise
      p.clips[0].typeStyle.motionTime = 0.6
      p.clips[1].typeStyle.motion = .pop
      let bounds = CGRect(x: 0, y: 0, width: 320, height: 568)
      let frame = CIImage(color: .black).cropped(to: bounds)
      let context = CIContext()
      for mode in CaptionMode.allCases {
        p.captions?.mode = mode
        guard let cc = p.captions else { throw failure("Missing captions") }
        let overlay = CaptionOverlay(cc)
        let early = overlay.draw(frame, at: 0.15, size: bounds.size)
        let late = overlay.draw(frame, at: 1.4, size: bounds.size)
        guard let x = context.createCGImage(early, from: bounds),
          let y = context.createCGImage(late, from: bounds),
          UIImage(cgImage: x).pngData() != UIImage(cgImage: y).pngData()
        else { throw failure("Static caption " + mode.rawValue) }
      }
      p.captions?.mode = .karaoke
      try p.save()
      let saved = try JSONDecoder().decode(Project.self, from: Data(contentsOf: p.json))
      guard saved.captions == p.captions, saved.clips == p.clips else {
        throw failure("Styled draft")
      }
      current = p
      log("Exporting timed captions")
      let movie = try await Media.export(p, 720)
      let g = AVAssetImageGenerator(asset: AVURLAsset(url: movie))
      g.requestedTimeToleranceBefore = .zero
      g.requestedTimeToleranceAfter = .zero
      for t in [0.25, 1.25, 3.2, 5.2] {
        let img = try await g.image(at: time(t)).image
        try UIImage(cgImage: img).pngData()?.write(
          to: root.appendingPathComponent("caption-\(t).png"))
      }
      log(
        "PASS caption grouping, manual tap sync, time scaling, four caption modes, title motion persistence and export"
      )
    }
  }
#endif
