import AVFoundation
import Speech
import SwiftUI

struct Spoken: Codable, Equatable {
  var text: String, at: Double, end: Double
}
struct Caption: Codable, Identifiable, Equatable {
  var id = UUID()
  var words: [Spoken]
  var at: Double { words.first?.at ?? 0 }
  var end: Double { words.last?.end ?? 0 }
  var text: String { words.map(\.text).joined(separator: " ") }
  mutating func replace(_ line: String) {
    let items = line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    if items.count == words.count {
      for i in items.indices { words[i].text = items[i] }
      return
    }
    let t = at
    let step = (end - at) / Double(max(1, items.count))
    words = items.enumerated().map { i, v in
      Spoken(text: v, at: t + step * Double(i), end: t + step * Double(i + 1))
    }
  }
  static func grouped(_ tokens: [Spoken], until duration: Double) -> [Caption] {
    var result = [Caption]()
    var line = [Spoken]()
    func flush() {
      guard !line.isEmpty else { return }
      result.append(Caption(words: line))
      line = []
    }
    for var w in tokens.sorted(by: { $0.at < $1.at })
    where w.at.isFinite && w.end.isFinite && w.at < duration && !w.text.isEmpty {
      w.at = max(0, w.at)
      w.end = min(duration, max(w.at + 0.06, w.end))
      if let last = line.last, let first = line.first,
        w.at - last.end > 0.55 || line.count >= 6 || w.end - first.at > 3.5
          || line.reduce(w.text.count, { $0 + $1.text.count + 1 }) > 34
      {
        flush()
      }
      line.append(w)
      if let last = w.text.last, ".!?。！？".contains(last) { flush() }
    }
    flush()
    for i in result.indices {
      let n = result[i].words.count - 1
      let next = i + 1 < result.count ? result[i + 1].at : duration
      result[i].words[n].end = min(next, result[i].end + 0.24)
    }
    return result
  }
}
struct Captions: Codable, Equatable {
  var lines: [Caption]
  var mode: CaptionMode?, accent: WordColor?, face: String?, box: Bool?
  var highlight = true, placement = 0.82, scale = 1.0
}

@available(iOS 26.0, *)
enum LocalSpeech {
  static func languages() async -> [Locale] {
    let locales =
      SpeechTranscriber.isAvailable
      ? await SpeechTranscriber.supportedLocales : await DictationTranscriber.supportedLocales
    return locales.sorted { label($0) < label($1) }
  }
  static func label(_ locale: Locale) -> String {
    Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
  }
  static func words(_ text: AttributedString, _ range: CMTimeRange, offset: Double) -> [Spoken] {
    var output = [Spoken]()
    func append(_ raw: String, _ r: CMTimeRange) {
      let parts = raw.split(whereSeparator: { $0.isWhitespace })
      guard !parts.isEmpty, r.start.seconds.isFinite, r.duration.seconds.isFinite else { return }
      let dt = r.duration.seconds / Double(parts.count)
      for (i, word) in parts.enumerated() {
        let t = r.start.seconds + Double(i) * dt + offset
        if word.allSatisfy({ $0.isPunctuation }), !output.isEmpty {
          output[output.count - 1].text += String(word)
        } else {
          output.append(Spoken(text: String(word), at: t, end: t + dt))
        }
      }
    }
    for run in text.runs {
      let raw = String(text[run.range].characters)
      if let r = run.audioTimeRange {
        append(raw, r)
      } else if !output.isEmpty
        && raw.trimmingCharacters(in: .whitespacesAndNewlines).allSatisfy({ $0.isPunctuation })
      {
        output[output.count - 1].text += raw.trimmingCharacters(in: .whitespacesAndNewlines)
      }
    }
    if output.isEmpty { append(String(text.characters), range) }
    return output
  }
  static func transcribe(
    _ url: URL, locale: Locale, offset: Double, status: @escaping @MainActor (String) -> Void
  ) async throws -> [Spoken] {
    let module: any SpeechModule
    let collect: @Sendable () async throws -> [Spoken]
    if SpeechTranscriber.isAvailable,
      let language = await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    {
      let t = SpeechTranscriber(
        locale: language, transcriptionOptions: [], reportingOptions: [],
        attributeOptions: [.audioTimeRange])
      module = t
      collect = {
        var tokens = [Spoken]()
        for try await result in t.results {
          try Task.checkCancellation()
          tokens += words(result.text, result.range, offset: offset)
        }
        return tokens
      }
    } else {
      guard let language = await DictationTranscriber.supportedLocale(equivalentTo: locale) else {
        throw failure("This language is unavailable on this iPhone.")
      }
      let t = DictationTranscriber(
        locale: language, contentHints: [], transcriptionOptions: [], reportingOptions: [],
        attributeOptions: [.audioTimeRange])
      module = t
      collect = {
        var tokens = [Spoken]()
        for try await result in t.results {
          try Task.checkCancellation()
          tokens += words(result.text, result.range, offset: offset)
        }
        return tokens
      }
    }
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      await status("Downloading language…")
      try await request.downloadAndInstall()
    }
    try Task.checkCancellation()
    await status("Listening on this iPhone…")
    let analyzer = SpeechAnalyzer(modules: [module])
    let audio = try AVAudioFile(forReading: url)
    return try await withTaskCancellationHandler {
      let reader = Task { try await collect() }
      do {
        try await analyzer.start(inputAudioFile: audio, finishAfterFile: true)
        let tokens = try await reader.value
        try Task.checkCancellation()
        return tokens
      } catch {
        reader.cancel()
        await analyzer.cancelAndFinishNow()
        throw error
      }
    } onCancel: {
      Task { await analyzer.cancelAndFinishNow() }
    }
  }
  static func generate(
    _ project: Project, source: Sound?, locale: Locale,
    status: @escaping @MainActor (String) -> Void
  ) async throws -> [Caption] {
    var p = project
    p.captions = nil
    var offset = 0.0
    if var source {
      offset = source.at
      source.duration = min(source.duration, p.duration - offset)
      guard source.duration > 0 else { throw failure("This track starts after the video ends.") }
      source.at = 0
      source.volume = 1
      source.muted = false
      source.keys = []
      source.duck = nil
      source.groupID = nil
      source.fadeIn = 0
      source.fadeOut = 0
      p.sounds = [source]
      p.music = nil
      for i in p.clips.indices { p.clips[i].detached = true }
    }
    let edit = try await Edit.make(p, 540)
    let url = try await AudioFiles.m4a(edit.asset, mix: edit.audio)
    defer { try? files.removeItem(at: url) }
    try Task.checkCancellation()
    let tokens = try await transcribe(url, locale: locale, offset: offset, status: status)
    let lines = Caption.grouped(tokens, until: p.duration)
    guard !lines.isEmpty else {
      throw failure("No speech recognized. Check the language or select a clearer vocal track.")
    }
    return lines
  }
}

// Only the current phrase is rasterized. Long transcripts do not allocate a bitmap for every word.
final class CaptionOverlay: @unchecked Sendable {
  let captions: Captions
  private var cached: (UUID, Int, CIImage)?
  private let lock = NSLock()
  init(_ captions: Captions) { self.captions = captions }
  func draw(_ frame: CIImage, at now: Double, size: CGSize) -> CIImage {
    let lines = captions.lines
    var low = 0
    var high = lines.count
    while low < high {
      let mid = (low + high) / 2
      if lines[mid].at <= now { low = mid + 1 } else { high = mid }
    }
    guard low > 0 else { return frame }
    let line = lines[low - 1]
    guard now < line.end else { return frame }
    let mode = captions.mode ?? .line
    let active =
      (mode != .line || captions.highlight) ? (line.words.lastIndex { $0.at <= now } ?? 0) : -1
    lock.lock()
    defer { lock.unlock() }
    if let cached, cached.0 == line.id, cached.1 == active {
      return cached.2.composited(over: frame)
    }
    let n = min(size.width, size.height) * 0.062 * captions.scale
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.lineBreakMode = .byWordWrapping
    let str = NSMutableAttributedString()
    let accent = (captions.accent ?? .lime).ink
    let font = Lettering(face: captions.face ?? "Bold").font(n)
    let shadow = NSShadow()
    shadow.shadowColor = UIColor.black
    shadow.shadowBlurRadius = n * 0.12
    shadow.shadowOffset = CGSize(width: 0, height: n * 0.035)
    for (i, word) in line.words.enumerated() {
      if mode == .solo && i != active { continue }
      let hidden = mode == .reveal && i > active
      let highlighted = mode == .karaoke ? i <= active : i == active
      let base =
        captions.accent == .white && active >= 0
        ? UIColor.white.withAlphaComponent(0.55) : UIColor.white
      var attributes: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: hidden ? UIColor.clear : (highlighted ? accent : base),
        .paragraphStyle: style,
      ]
      if captions.box == false && !hidden {
        attributes[.shadow] = shadow
        attributes[.strokeColor] = UIColor.black
        attributes[.strokeWidth] = -3.0
      }
      str.append(
        NSAttributedString(string: (str.length == 0 ? "" : " ") + word.text, attributes: attributes)
      )
    }
    let pad = n * 0.34
    let maxW = size.width * 0.92
    let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
    let rect = str.boundingRect(
      with: CGSize(width: maxW - 2 * pad, height: size.height), options: options, context: nil)
    let canvas = CGSize(
      width: min(maxW, ceil(rect.width + 2 * pad + 3)),
      height: min(size.height, ceil(rect.height + 2 * pad + 2)))
    let fmt = UIGraphicsImageRendererFormat()
    fmt.scale = 1
    let image = UIGraphicsImageRenderer(size: canvas, format: fmt).image { _ in
      if captions.box != false {
        UIColor.black.withAlphaComponent(0.76).setFill()
        UIBezierPath(roundedRect: CGRect(origin: .zero, size: canvas), cornerRadius: n * 0.32)
          .fill()
      }
      str.draw(
        with: CGRect(origin: .zero, size: canvas).insetBy(dx: pad, dy: pad), options: options,
        context: nil)
    }
    guard let overlay = CIImage(image: image) else { return frame }
    let y = min(
      size.height - canvas.height,
      max(0, size.height * (1 - captions.placement) - canvas.height / 2))
    let layer = overlay.transformed(
      by: .init(translationX: round((size.width - canvas.width) / 2), y: round(y)))
    cached = (line.id, active, layer)
    return layer.composited(over: frame)
  }
}
