import AVFoundation
import SwiftUI

struct GainPoint: Codable, Equatable {
  var x: Double
  var level: Double
}
func precise(_ t: Double) -> String {
  let n = Int((max(0, t) * 100).rounded())
  return String(format: "%02d:%02d.%02d", n / 6000, n / 100 % 60, n % 100)
}
extension Sound {
  var keys: [GainPoint] {
    get { automation ?? [] }
    set { automation = newValue.sorted { $0.x < $1.x } }
  }
  func level(_ x: Double) -> Double {
    let list = keys
    guard let first = list.first, let last = list.last else { return 1 }
    if x <= first.x { return first.level }
    for (a, b) in zip(list, list.dropFirst()) where x <= b.x {
      return a.level + (b.level - a.level) * (x - a.x) / max(0.000001, b.x - a.x)
    }
    return last.level
  }
  func gain(_ local: Double, _ total: Double) -> Double {
    let fi = min(total, fadeIn)
    let fo = min(total - fi, fadeOut)
    let f = min(1, fi > 0 ? local / fi : 1, fo > 0 ? (total - local) / fo : 1)
    return max(0, min(1, volume * level(start + local) * f))
  }
  func envelope(_ m: AVMutableAudioMixInputParameters, _ t: CMTime, _ len: CMTime) {
    let total = len.seconds
    var points = [0.0, total, min(fadeIn, total), max(min(fadeIn, total), total - fadeOut)]
    points += keys.map { $0.x - start }.filter { $0 > 0 && $0 < total }
    if !keys.isEmpty {
      for i in 1..<16 {
        points.append(fadeIn * Double(i) / 16)
        points.append(total - fadeOut * Double(i) / 16)
      }
    }
    let ticks = Set(points.filter { $0 >= 0 && $0 <= total }.map { time($0).value }).sorted()
    for (x, y) in zip(ticks, ticks.dropFirst()) {
      let a = CMTime(value: x, timescale: 600)
      let b = CMTime(value: y, timescale: 600)
      m.setVolumeRamp(
        fromStartVolume: Float(gain(a.seconds, total)), toEndVolume: Float(gain(b.seconds, total)),
        timeRange: .init(start: t + a, duration: b - a))
    }
  }
  func trimmed(_ left: Bool, to value: Double, limit: Double) -> Sound {
    var b = self
    let minLen = min(0.04, duration)
    if left {
      let delta = max(-min(at, start), min(value - at, duration - minLen))
      b.start += delta
      b.at += delta
      b.duration -= delta
    } else {
      b.duration = max(minLen, min(length - start, limit - at, value - at))
    }
    b.normalize()
    return b
  }
}
extension Session {
  func audition(_ a: Sound, mark: Double? = nil) {
    if loopRange != nil {
      pause()
      return
    }
    var begin = a.at
    var end = min(p.duration, a.end)
    if let mark, abs(position - mark) > 0.04 {
      begin = max(a.at, min(mark, position))
      end = min(end, max(mark, position))
    }
    guard end > begin else { return }
    pause()
    loopRange = begin...end
    seek(begin)
    player.play()
    playing = true
  }
  func snapTime(_ v: Double, for a: Sound, tolerance: Double, excluding: Set<UUID> = []) -> Double {
    guard snapping else { return v }
    var stops = [0.0, p.duration, position]
    stops += p.clips.indices.map { p.offset($0) }
    for b in lanes where b.id != a.id && !excluding.contains(b.id) { stops += [b.at, b.end] }
    if let hit = nearestBeat(v, tolerance: tolerance) { stops.append(hit) }
    return stops.filter { abs($0 - v) < tolerance }.min { abs($0 - v) < abs($1 - v) } ?? v
  }
  func commit(_ a: Sound, merge: Bool = false) {
    guard lanes.first(where: { $0.id == a.id })?.locked != true else { return }
    selectedSound = a.id
    update(a, merge: merge)
  }
  func cutMiddle(_ a: Sound, from x: Double, to y: Double) {
    guard !a.protected else {
      error = "Unlock audio before cutting."
      return
    }
    let l = min(x, y)
    let r = max(x, y)
    guard l - a.at >= 0.04, a.end - r >= 0.04, r - l >= 0.01 else {
      error = "Mark two points inside this track, leaving at least 0.04 seconds on either side."
      return
    }
    var q = p
    q.materialize(a)
    guard let i = q.sounds.firstIndex(where: { $0.id == a.id }) else { return }
    var left = a.trimmed(false, to: l, limit: p.duration)
    var right = a.trimmed(true, to: r, limit: p.duration)
    left.fadeOut = 0
    right.fadeIn = 0
    right.id = UUID()
    q.sounds[i] = left
    if q.rippleAudio == true {
      q.ripple([(l, r)])
      right.at = l
    }
    q.sounds.insert(right, at: i + 1)
    selectedSound = right.id
    apply(q, index, jump: false)
  }
  func pasteSound() {
    guard let first = clipboard else { return }
    do {
      let q = try arrange(.paste(audioInsertionTime), [first] + extraCopies)
      soloID = nil
      selectedSound = q.sounds[p.sounds.count].id
      apply(q, index, jump: false)
    } catch { self.error = error.localizedDescription }
  }
  func solo(_ a: Sound) {
    pause()
    soloID = soloID == a.id ? nil : a.id
    prepare()
  }
  func previewProject() -> Project {
    var q = p
    if let soloID, lanes.contains(where: { $0.id == soloID }) {
      for i in q.clips.indices { q.clips[i].silent = q.clips[i].id != soloID }
      for i in q.sounds.indices { q.sounds[i].muted = q.sounds[i].id != soloID }
    }
    return q
  }
  func crossfade(_ a: Sound) {
    guard !a.protected else {
      error = "Unlock audio before crossfading."
      return
    }
    guard
      let next = lanes.filter({ $0.id != a.id && $0.at > a.at && !$0.protected }).min(by: {
        $0.at < $1.at
      })
    else {
      error = "Place a second unlocked track after this one first."
      return
    }
    var q = p
    var x = a
    var y = next
    let overlap = min(0.5, x.duration / 2, y.duration / 2)
    y.at = x.end - overlap
    x.fadeOut = overlap
    y.fadeIn = overlap
    x.fadeIn = min(x.fadeIn, x.duration - overlap)
    y.fadeOut = min(y.fadeOut, y.duration - overlap)
    for b in [x, y] {
      q.materialize(b)
      if let i = q.sounds.firstIndex(where: { $0.id == b.id }) { q.sounds[i] = b }
    }
    apply(q, index, jump: false)
  }
  func analyze(_ a: Sound, mode: String) async {
    pause()
    busy = "Analyzing audio…"
    defer { busy = "" }
    let data = await waveform(p.folder.appendingPathComponent(a.file))
    guard !data.isEmpty else {
      error = "Couldn’t read the waveform."
      return
    }
    let dt = a.length / Double(data.count)
    let lo = max(0, min(data.count - 1, Int(a.start / dt)))
    let hi = min(data.count, max(lo + 1, Int(ceil((a.start + a.duration) / dt))))
    let peak = data[lo..<hi].max() ?? 0
    guard peak > 0.0001 else {
      error = "No audible signal in this section."
      return
    }
    var b = a
    if mode == "Normalize" {
      b.volume = min(1, 0.94 / Double(peak))
      commit(b)
      return
    }
    var intervals = [ClosedRange<Double>]()
    var first: Int?
    for i in lo...hi {
      if i < hi && data[i] > max(0.006, peak * 0.045) {
        if first == nil { first = i }
      } else if let f = first {
        let start = max(a.at, a.at + Double(f) * dt - a.start - 0.04)
        let end = min(a.end, a.at + Double(i) * dt - a.start + 0.06)
        if let prev = intervals.last, start - prev.upperBound < 0.22 {
          intervals[intervals.count - 1] = prev.lowerBound...end
        } else if end > start {
          intervals.append(start...end)
        }
        first = nil
      }
    }
    guard !intervals.isEmpty else {
      error = "No clear signal detected."
      return
    }
    if mode == "Duck" {
      var q = p
      var changed = false
      for var other in lanes
      where other.id != a.id && other.locked != true && other.volumeLocked != true
        && other.at < a.end && other.end > a.at
      {
        var pts = [GainPoint]()
        for region in intervals where region.lowerBound < other.end && region.upperBound > other.at
        {
          let l = max(other.at, region.lowerBound) - other.at + other.start
          let r = min(other.end, region.upperBound) - other.at + other.start
          pts += [
            GainPoint(x: l - 0.08, level: 1), GainPoint(x: l, level: 0.25),
            GainPoint(x: r, level: 0.25), GainPoint(x: r + 0.12, level: 1),
          ]
        }
        guard !pts.isEmpty else { continue }
        other.keys = pts
        q.materialize(other)
        if let i = q.sounds.firstIndex(where: { $0.id == other.id }) {
          q.sounds[i] = other
          changed = true
        }
      }
      if changed {
        apply(q, index, jump: false)
      } else {
        error = "Add overlapping audio before ducking."
      }
      return
    }
    guard !a.protected else {
      error = "Unlock audio before removing silence."
      return
    }
    guard intervals.count <= 60 else {
      error = "Split this long recording into shorter sections first."
      return
    }
    var q = p
    q.materialize(a)
    guard let idx = q.sounds.firstIndex(where: { $0.id == a.id }) else { return }
    var pieces = [Sound]()
    var cursor = a.at
    for region in intervals where region.upperBound - region.lowerBound >= 0.04 {
      var piece = a.trimmed(true, to: region.lowerBound, limit: p.duration).trimmed(
        false, to: region.upperBound, limit: p.duration)
      if !pieces.isEmpty { piece.id = UUID() }
      piece.at = cursor
      piece.fadeIn = 0.008
      piece.fadeOut = 0.008
      cursor += piece.duration
      pieces.append(piece)
    }
    guard !pieces.isEmpty else { return }
    q.sounds.replaceSubrange(idx...idx, with: pieces)
    apply(q, index, jump: false)
  }
}
