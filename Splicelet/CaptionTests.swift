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
      log("PASS caption grouping, draft persistence and export")
    }
  }
#endif
