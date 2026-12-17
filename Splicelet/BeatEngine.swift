import AVFoundation
import Accelerate
import SwiftUI

let beatGold = Color(red: 1, green: 0.78, blue: 0.33)

struct Beat: Codable, Equatable {
  var time: Double
  var strength: Double
  var strong: Bool { strength >= 0.72 }
}

struct BeatMap: Codable, Equatable {
  var track: UUID
  var beats: [Beat]
  var bpm: Double?
  var speed: Double

  init(_ a: Sound, beats: [Beat], bpm: Double?) {
    track = a.id
    let speed = a.speed ?? 1
    self.speed = speed
    self.bpm = bpm
    self.beats = beats.map { Beat(time: ($0.time - a.at + a.start) * speed, strength: $0.strength) }
  }

  func visible(_ a: Sound, limit: Double) -> [Beat] {
    guard track == a.id else { return [] }
    return beats.compactMap { b in
      let t = a.at + b.time / (a.speed ?? 1) - a.start
      guard t >= a.at - 0.0001, t <= min(limit, a.end) + 0.0001 else { return nil }
      return Beat(time: max(a.at, t), strength: b.strength)
    }
  }
}

enum BeatEngine {
  // Sum transient energy in short windows. The difference channel gives more
  // weight to sharp attacks than a steady sustained note of similar loudness.
  static func detect(_ url: URL, sound: Sound, sensitivity: Double) async throws -> BeatMap {
    let asset = AVURLAsset(url: url)
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
      throw failure("This track has no audio.")
    }
    let range = try await track.load(.timeRange)
    let speed = sound.speed ?? 1
    let reader = try AVAssetReader(asset: asset)
    reader.timeRange = CMTimeRangeGetIntersection(
      range,
      otherRange:
        CMTimeRange(
          start: range.start + time(sound.start * speed), duration: time(sound.duration * speed)))
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false,
      ])
    guard reader.canAdd(output) else { throw failure("Cannot analyze this audio format.") }
    reader.add(output)
    guard reader.startReading() else { throw reader.error ?? failure("Cannot read audio.") }
    defer { reader.cancelReading() }
    var energy = [Double]()
    var window = [Float]()
    var diff = [Float]()
    var previous: Float = 0
    var dt = 0.01
    while let sample = output.copyNextSampleBuffer() {
      try Task.checkCancellation()
      guard let block = CMSampleBufferGetDataBuffer(sample),
        let format = CMSampleBufferGetFormatDescription(sample),
        let fmt = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee
      else { continue }
      let channels = max(1, Int(fmt.mChannelsPerFrame))
      let n = max(1, Int((fmt.mSampleRate * speed * 0.01).rounded()))
      dt = Double(n) / fmt.mSampleRate / speed
      let size = CMBlockBufferGetDataLength(block)
      guard size > 0, size % 4 == 0 else { continue }
      var data = [Float](repeating: 0, count: size / 4)
      guard
        data.withUnsafeMutableBytes({ buf in
          CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: size, destination: buf.baseAddress!)
        }) == noErr
      else { throw failure("Couldn’t decode this track.") }
      for frame in 0..<(data.count / channels) {
        let start = frame * channels
        var value = data[start]
        for ch in 1..<channels where abs(data[start + ch]) > abs(value) { value = data[start + ch] }
        window.append(value)
        diff.append(value - previous)
        previous = value
        if window.count == n {
          let level = vDSP.rootMeanSquare(window) + 1.8 * vDSP.rootMeanSquare(diff)
          energy.append(log1p(32 * Double(level)))
          window.removeAll(keepingCapacity: true)
          diff.removeAll(keepingCapacity: true)
        }
      }
    }
    if let error = reader.error { throw error }
    return try analyze(energy, dt: dt, sound: sound, sensitivity: sensitivity)
  }

  static func analyze(_ energy: [Double], dt: Double, sound: Sound, sensitivity: Double) throws
    -> BeatMap
  {
    guard energy.count > 10 else { throw failure("Choose a longer music clip.") }
    var flux = [Double](repeating: 0, count: energy.count)
    for i in energy.indices {
      let base = i > 1 ? energy[i - 2] : (i == 0 ? 0 : energy[0])
      flux[i] = max(0, energy[i] - base)
    }
    let peak = flux.max() ?? 0
    var hits = [Int]()
    for i in flux.indices {
      let v = flux[i]
      guard v > max(0.025, peak * (0.30 - 0.27 * sensitivity)),
        i == 0 || flux[i - 1] < v, i + 1 == flux.count || flux[i + 1] <= v
      else { continue }
      let region = flux[max(0, i - 22)..<min(i + 23, flux.count)]
      let avg = region.reduce(0, +) / Double(region.count)
      guard v > avg * (4.2 - 2.8 * sensitivity) else { continue }
      if let last = hits.last, Double(i - last) * dt < 0.18 {
        if flux[last] < v { hits[hits.count - 1] = i }
      } else {
        hits.append(i)
      }
    }
    guard hits.count >= 2 else {
      throw failure("No steady attacks found. Raise sensitivity or mark beats by hand.")
    }
    let reference = hits.map { flux[$0] }.sorted()[hits.count * 4 / 5]
    let beats = hits.map {
      Beat(time: sound.at + Double($0) * dt, strength: min(1, 0.85 * flux[$0] / reference))
    }
    // Vote for a recurring interval, allowing for missed beats and small tempo changes.
    var votes = [Int: Double]()
    for (i, h) in hits.enumerated() {
      for j in (i + 1)..<min(i + 5, hits.count) {
        let gap = Double(hits[j] - h) * dt
        if gap > 2.1 { break }
        for divisor in 1...3 {
          let tempo = 60 * Double(divisor) / gap
          guard tempo >= 55 && tempo <= 200 else { continue }
          let bin = Int(tempo.rounded())
          for k in (bin - 2)...(bin + 2) {
            votes[k, default: 0] += (3 - abs(Double(k) - tempo)) / (Double(j - i) * Double(divisor))
          }
        }
      }
    }
    let bpm = votes.keys.sorted().max { votes[$0]! < votes[$1]! }
    return BeatMap(sound, beats: beats, bpm: bpm.map(Double.init))
  }

  static func grid(_ sound: Sound, bpm: Double, anchor: Double) -> BeatMap {
    let step = 60 / max(30, min(300, bpm))
    let first = Int(ceil((sound.at - anchor) / step - 0.00001))
    let last = Int(floor((sound.end - anchor) / step + 0.00001))
    let beats = (first...max(first, last)).map { i in
      Beat(time: anchor + Double(i) * step, strength: i % 4 == 0 ? 1 : 0.5)
    }
    return BeatMap(sound, beats: beats, bpm: bpm)
  }
}

enum BeatTransition: String, Codable, CaseIterable {
  case cut = "Cut"
  case dissolve = "Dissolve"
  case flash = "Flash"
  case zoom = "Zoom"
  case fade = "Fade"
}
extension Clip {
  var transition: BeatTransition {
    get { dissolve ? (beatTransition ?? .dissolve) : .cut }
    set {
      dissolve = newValue != .cut
      beatTransition = newValue == .cut || newValue == .dissolve ? nil : newValue
    }
  }
}
extension Project {
  // Keep both ends of the selected range fixed. Align the midpoint of each
  // transition to its beat and solve for the overlaps as durations change.
  func synced(
    _ range: ClosedRange<Int>, beats: [Beat], every: Int, style: BeatTransition, music: Sound
  ) throws -> Project {
    let lo = range.lowerBound
    let hi = range.upperBound
    guard clips.indices.contains(lo), clips.indices.contains(hi), hi > lo, every > 0 else {
      throw failure("Select at least two consecutive clips.")
    }
    let start = offset(lo)
    let finish = offset(hi) + clips[hi].duration
    let possible = beats.filter { $0.time > start + 0.12 && $0.time < finish - 0.12 }
    let count = hi - lo
    let needed = 1 + (count - 1) * every
    guard possible.count >= needed else {
      throw failure("Not enough beats inside this range. Try a shorter interval or fewer clips.")
    }
    // Respect the selected cadence. If the selection starts mid-measure,
    // allow a shorter pickup rather than dropping the last cut.
    let index = min(every - 1, possible.count - needed)
    let cuts = (0..<count).map { possible[index + $0 * every].time }
    if style == .flash && zip(cuts, cuts.dropFirst()).contains(where: { $1 - $0 < 0.5 }) {
      throw failure(
        "Flash cuts are too close together. Choose a longer interval or a different transition.")
    }
    var q = self
    if clips[range].contains(where: { $0.id == music.id && $0.detached != true }) {
      q.materialize(music)
    }
    for i in lo..<hi { q.clips[i].transition = style }
    for _ in 0..<12 {
      let overlaps = (lo...hi).map { q.overlap($0) }
      for i in range {
        let j = i - lo
        let left = i == lo ? start : cuts[j - 1] - overlaps[j] / 2
        let right = i == hi ? finish : cuts[j] + overlaps[j + 1] / 2
        let rate = (clips[i].end - clips[i].start) / max(0.01, right - left)
        q.clips[i].rate = rate
      }
    }
    guard abs(q.duration - duration) < 0.004, abs(q.offset(lo) - start) < 0.004,
      abs(q.offset(hi) + q.clips[hi].duration - finish) < 0.004,
      range.allSatisfy({ (0.1...10).contains(q.clips[$0].rate) }),
      (lo..<hi).allSatisfy({ abs(q.offset($0 + 1) + q.overlap($0 + 1) / 2 - cuts[$0 - lo]) < 0.005 }
      )
    else {
      throw failure(
        "These beats need extreme speeds or would move a neighboring transition. Change the range or interval."
      )
    }
    return q
  }
}

extension Session {
  var rhythmTrack: Sound? {
    guard let id = p.beatMap?.track else { return nil }
    return lanes.first { $0.id == id }
  }
  var beats: [Beat] {
    guard let a = rhythmTrack else { return [] }
    return p.beatMap?.visible(a, limit: p.duration) ?? []
  }
  var tempo: Double? {
    guard let map = p.beatMap, let bpm = map.bpm, let a = rhythmTrack else { return nil }
    return bpm * (a.speed ?? 1) / map.speed
  }
  func storeBeats(_ map: BeatMap?) {
    guard p.beatMap != map else { return }
    var next = p
    next.beatMap = map
    next.updated = Date()
    do { try next.save() } catch {
      self.error = error.localizedDescription
      return
    }
    // Marker-only changes must not interrupt playback while tapping to the music.
    past.append(p)
    if past.count > 50 { past.removeFirst() }
    future = []
    lastChange = .distantPast
    p = next
  }
  func detectBeats(_ a: Sound, sensitivity: Double) async {
    pause()
    busy = "Listening for beats…"
    defer { busy = "" }
    let old = p
    do {
      let map = try await BeatEngine.detect(
        p.folder.appendingPathComponent(a.file), sound: a, sensitivity: sensitivity)
      guard old == p, !Task.isCancelled else { return }
      storeBeats(map)
    } catch { self.error = error.localizedDescription }
  }
  func editBeat(_ a: Sound, index: Int?, to t: Double?, strong: Bool = true) {
    var points = p.beatMap?.track == a.id ? beats : []
    if let index {
      guard points.indices.contains(index) else { return }
      points.remove(at: index)
    }
    if let t {
      guard t >= a.at, t <= min(a.end, p.duration),
        !points.contains(where: { abs($0.time - t) < 0.035 })
      else { return }
      points.append(Beat(time: t, strength: strong ? 1 : 0.45))
    }
    points.sort { $0.time < $1.time }
    let gaps = zip(points, points.dropFirst()).map { $1.time - $0.time }.sorted()
    let estimate = gaps.isEmpty ? nil : 60 / gaps[gaps.count / 2]
    storeBeats(points.isEmpty ? nil : BeatMap(a, beats: points, bpm: estimate))
    UISelectionFeedbackGenerator().selectionChanged()
  }
  func nearestBeat(_ t: Double, tolerance: Double) -> Double? {
    guard snapBeats else { return nil }
    return beats.map(\.time).filter { abs(t - $0) < tolerance }.min { abs(t - $0) < abs(t - $1) }
  }
  func applySync(_ proposal: Project, original: Project) throws {
    guard original == p else { throw failure("Draft changed. Preview the sync again.") }
    var next = proposal
    next.updated = Date()
    try next.save()
    soloID = nil
    apply(next, index, jump: false, alreadySaved: true)
    followPlayhead()
  }
}
