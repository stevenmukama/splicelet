import AVFoundation
import SwiftUI

enum GainCurve: String, Codable, CaseIterable {
  case linear = "Linear"
  case smooth = "Smooth"
  case power = "Equal power"
  case exponential = "Exponential"
  func shape(_ t: Double) -> Double {
    let u = min(1, max(0, t))
    switch self {
    case .linear: return u
    case .smooth: return u * u * (3 - 2 * u)
    case .power: return sin(u * .pi / 2)
    case .exponential: return u * u
    }
  }
}
extension Array where Element == GainPoint {
  func value(at x: Double, curve: GainCurve) -> Double {
    guard let first, let last else { return 1 }
    if x <= first.x { return first.level }
    if x >= last.x { return last.level }
    var lo = 0
    var hi = count - 1
    while hi - lo > 1 {
      let mid = (lo + hi) / 2
      if self[mid].x < x { lo = mid } else { hi = mid }
    }
    let a = self[lo]
    let b = self[hi]
    return a.level + (b.level - a.level) * curve.shape((x - a.x) / Swift.max(0.000001, b.x - a.x))
  }
}

extension Sound {
  func applyingPattern(_ other: Sound) -> Sound {
    var b = self
    let scale = duration / other.duration
    let visible = other.keys.filter { $0.x > other.start && $0.x < other.start + other.duration }
    var points = visible.map { GainPoint(x: start + ($0.x - other.start) * scale, level: $0.level) }
    points.append(GainPoint(x: start, level: other.level(other.start)))
    points.append(GainPoint(x: start + duration, level: other.level(other.start + other.duration)))
    b.keys = keys.filter { $0.x < start || $0.x > start + duration } + points
    b.keyCurve = other.keyCurve
    return b
  }
}

struct DuckSettings {
  var depth = 0.7, attack = 0.12, release = 0.36, sensitivity = 0.55
  func envelope(_ regions: [ClosedRange<Double>], on a: Sound) -> [GainPoint] {
    var merged = [ClosedRange<Double>]()
    for r in regions where r.lowerBound < a.end && r.upperBound > a.at {
      if let last = merged.last, r.lowerBound - last.upperBound <= attack + release {
        merged[merged.count - 1] = last.lowerBound...max(last.upperBound, r.upperBound)
      } else {
        merged.append(r)
      }
    }
    return merged.flatMap { r -> [GainPoint] in
      let x = r.lowerBound - a.at + a.start
      let y = r.upperBound - a.at + a.start
      return [
        .init(x: x - attack, level: 1), .init(x: x, level: 1 - depth),
        .init(x: y, level: 1 - depth), .init(x: y + release, level: 1),
      ]
    }
  }
}

// One frame per 50 ms, decoded in blocks. No PCM is retained between reads.
struct MixFrame {
  var left = 0.0, right = 0.0, energy = 0.0
  var samples = 0
  var rms: Double { sqrt(energy / Double(max(1, samples))) }
  var peak: Double { max(left, right) }
  static func read(_ asset: AVAsset, mix: AVAudioMix? = nil, range: CMTimeRange) async throws
    -> [MixFrame]
  {
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard !tracks.isEmpty, range.duration.seconds > 0 else { return [] }
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderAudioMixOutput(
      audioTracks: tracks,
      audioSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 2, AVSampleRateKey: 44100,
      ])
    output.audioMix = mix
    guard reader.canAdd(output) else { throw failure("Unsupported audio format.") }
    reader.add(output)
    reader.timeRange = range
    guard reader.startReading() else { throw reader.error ?? failure("Cannot read mix.") }
    defer { reader.cancelReading() }
    var frames = Array(repeating: MixFrame(), count: max(1, Int(ceil(range.duration.seconds * 20))))
    var data = [Float]()
    while let buffer = output.copyNextSampleBuffer() {
      try Task.checkCancellation()
      guard let block = CMSampleBufferGetDataBuffer(buffer) else { continue }
      let bytes = CMBlockBufferGetDataLength(block)
      guard bytes > 0, bytes % 8 == 0 else { continue }
      if data.count < bytes / 4 { data = Array(repeating: 0, count: bytes / 4) }
      let status = data.withUnsafeMutableBytes {
        CMBlockBufferCopyDataBytes(
          block, atOffset: 0, dataLength: bytes, destination: $0.baseAddress!)
      }
      guard status == 0 else { throw failure("Unreadable audio samples.") }
      let start = (CMSampleBufferGetPresentationTimeStamp(buffer) - range.start).seconds
      for i in 0..<(bytes / 8) {
        let j = Int((start + Double(i) / 44100) * 20)
        guard frames.indices.contains(j) else { continue }
        let l = abs(Double(data[i * 2]))
        let r = abs(Double(data[i * 2 + 1]))
        frames[j].left = max(frames[j].left, l)
        frames[j].right = max(frames[j].right, r)
        frames[j].energy += (l * l + r * r) * 0.5
        frames[j].samples += 1
      }
    }
    if let error = reader.error { throw error }
    return frames
  }
  static func scan(_ a: Sound, folder: URL) async throws -> [MixFrame] {
    let asset = AVURLAsset(url: folder.appendingPathComponent(a.file))
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
      throw failure("Missing audio.")
    }
    let source = try await track.load(.timeRange)
    let rate = a.speed ?? 1
    let range = CMTimeRange(
      start: source.start + time(a.start * rate), duration: time(a.duration * rate))
    return try await read(asset, range: CMTimeRangeGetIntersection(source, otherRange: range))
  }
}

extension Session {
  func transitionTarget(_ a: Sound) -> Sound? {
    lanes.filter { $0.at > a.at && $0.id != a.id }.min { $0.at < $1.at }
  }
  func transition(_ a: Sound, seconds: Double, curve: GainCurve) throws -> Project {
    guard var b = transitionTarget(a), !a.protected, !b.protected else {
      throw failure("Choose two consecutive unlocked clips.")
    }
    guard a.end <= p.duration + 0.001 else {
      throw failure("Trim the first clip to the video end.")
    }
    var x = a
    let d = min(seconds, a.duration / 2, b.duration / 2)
    b.at = a.end - d
    x.fadeOut = d
    x.outgoing = curve
    b.fadeIn = d
    b.incoming = curve
    x.fadeIn = min(x.fadeIn, x.duration - d)
    b.fadeOut = min(b.fadeOut, b.duration - d)
    var next = p
    for item in [x, b] {
      next.materialize(item)
      if let i = next.sounds.firstIndex(where: { $0.id == item.id }) { next.sounds[i] = item }
    }
    return next
  }

  func ducked(_ voice: Sound, settings: DuckSettings) async throws -> Project {
    guard !isMuted(voice), voice.volume > 0 else {
      throw failure("Unmute the foreground clip first.")
    }
    var q = p
    let layers = lanes.filter {
      $0.id != voice.id && $0.locked != true && $0.volumeLocked != true && !isMuted($0)
        && $0.volume > 0
    }
    let frames = try await MixFrame.scan(voice, folder: q.folder)
    let levels = frames.map(\.rms)
    let top = levels.max() ?? 0
    guard top > 0.0001 else { throw failure("No foreground audio detected.") }
    let threshold = top * pow(10, -0.5 - settings.sensitivity * 1.6)
    let step = 0.05 / (voice.speed ?? 1)
    var regions = [ClosedRange<Double>]()
    for (i, level) in levels.enumerated() {
      let t = Double(i) * step
      guard t < voice.duration, level * voice.gain(t, voice.duration) > threshold * voice.volume
      else { continue }
      let l = voice.at + t
      let r = min(voice.end, l + step)
      if let last = regions.last, l - last.upperBound < 0.1 {
        regions[regions.count - 1] = last.lowerBound...r
      } else {
        regions.append(l...r)
      }
    }
    for var a in layers {
      let points = settings.envelope(regions, on: a)
      guard !points.isEmpty else { continue }
      a.duck = points
      q.materialize(a)
      if let i = q.sounds.firstIndex(where: { $0.id == a.id }) { q.sounds[i] = a }
    }
    guard q != p else {
      throw failure("No changes. Check sensitivity and overlapping unlocked audio.")
    }
    return q
  }

  func balanced() async throws -> Project {
    var q = p
    let layers = lanes.filter { !isMuted($0) && $0.volume > 0 && $0.at < q.duration }
    var stats = [(Sound, Double, Double)]()
    for a in layers {
      try Task.checkCancellation()
      let frames = try await MixFrame.scan(a, folder: q.folder)
      let step = 0.05 / (a.speed ?? 1)
      let visible = frames.prefix(Int(ceil((q.duration - a.at) / step)))
      let peak = visible.map(\.peak).max() ?? 0
      let gated = visible.map(\.rms).filter { $0 > max(0.0005, peak * 0.025) }
      guard !gated.isEmpty else { continue }
      let rms = sqrt(gated.reduce(0) { $0 + $1 * $1 } / Double(gated.count))
      stats.append((a, rms, peak))
    }
    for (a, rms, peak) in stats where a.locked != true && a.volumeLocked != true {
      let overlap = stats.filter { $0.0.end > a.at && $0.0.at < a.end }
      let starts = overlap.map { max(a.at, $0.0.at) }
      var gain = min(1, 0.14 / rms)
      for t in starts {
        let playing = overlap.filter { $0.0.at <= t && $0.0.end > t }
        let fixed = playing.filter { $0.0.locked == true || $0.0.volumeLocked == true }
        let headroom = 0.92 - fixed.reduce(0.0) { $0 + $1.2 * $1.0.volume }
        let count = playing.count - fixed.count
        gain = min(gain, max(0.01, headroom) / Double(count) / peak)
      }
      if isLinked(a), let i = q.clips.firstIndex(where: { $0.id == a.id }) {
        q.clips[i].volume = gain
      } else if let i = q.sounds.firstIndex(where: { $0.id == a.id }) {
        q.sounds[i].volume = gain
      }
    }
    guard q != p else { throw failure("No unlocked audible clips need balancing.") }
    return q
  }
}
