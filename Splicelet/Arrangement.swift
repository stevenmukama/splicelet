import SwiftUI

struct AudioGroup: Codable, Identifiable, Equatable {
  var id = UUID()
  var name: String
  var muted = false
  var locked = false
}

enum Arrangement {
  case move(Double)
  case volume(Double)
  case mute(Bool)
  case group, ungroup, delete
  case paste(Double)
  case duplicate
  case loop(Int?, Double)
  case replace(Sound)
  case alignStart, alignEnd, distribute
  case closeGaps(firstOnly: Bool)
  case lock(WritableKeyPath<Sound, Bool?>, Bool)
  case color(Double?)
}

extension Sound {
  var protected: Bool { locked == true || positionLocked == true || volumeLocked == true }

  func validate(_ next: Sound, in project: Project) throws {
    guard self != next else { return }
    var unlocked = self
    unlocked.locked = next.locked
    if project.group(self)?.locked == true || (locked == true && unlocked != next) {
      throw failure("Unlock this clip or group first.")
    }
    if positionLocked == true && (at != next.at || duration != next.duration || start != next.start)
    {
      throw failure("Unlock the clip position first.")
    }
    if volumeLocked == true
      && (volume != next.volume || muted != next.muted || keys != next.keys || fadeIn != next.fadeIn
        || fadeOut != next.fadeOut || keyCurve != next.keyCurve || incoming != next.incoming
        || outgoing != next.outgoing || duck != next.duck)
    {
      throw failure("Unlock the clip volume first.")
    }
  }
}

extension Project {
  func group(_ sound: Sound) -> AudioGroup? {
    audioGroups?.first { $0.id == sound.groupID }
  }

  // Shift only independent audio. Union overlapping cuts so time is removed once.
  mutating func ripple(_ spans: [(Double, Double)]) {
    var cuts = [(Double, Double)]()
    for span in spans.sorted(by: { $0.0 < $1.0 }) {
      if let last = cuts.last, last.1 >= span.0 {
        cuts[cuts.count - 1].1 = max(last.1, span.1)
      } else {
        cuts.append(span)
      }
    }
    var shifts = [UUID: Double]()
    var grouped = [UUID: Double]()
    for a in sounds {
      let fixed = a.locked == true || a.positionLocked == true || group(a)?.locked == true
      let delta = fixed ? 0 : cuts.reduce(0.0) { $0 + ($1.1 <= a.at ? $1.1 - $1.0 : 0) }
      shifts[a.id] = delta
      if let id = a.groupID { grouped[id] = min(grouped[id] ?? delta, delta) }
    }
    for i in sounds.indices {
      let a = sounds[i]
      let shift = a.groupID.flatMap { grouped[$0] } ?? shifts[a.id] ?? 0
      sounds[i].at = max(0, a.at - shift)
    }
  }
}

extension Session {
  var selectedAudio: [Sound] { lanes.filter { selectedSounds.contains($0.id) } }
  func isMuted(_ a: Sound) -> Bool { a.muted || p.group(a)?.muted == true }
  func toggleSelection(_ a: Sound) {
    pause()
    if !selectedSounds.insert(a.id).inserted { selectedSounds.remove(a.id) }
    selectedSound = a.id
  }
  func moving(_ a: Sound) -> [Sound] {
    var ids = selectedSounds.contains(a.id) ? selectedSounds : [a.id]
    let all = lanes
    let groups = Set(all.filter { ids.contains($0.id) }.compactMap(\.groupID))
    ids.formUnion(all.filter { $0.groupID.map(groups.contains) == true }.map(\.id))
    return all.filter { ids.contains($0.id) }
  }

  func arrange(_ action: Arrangement, _ input: [Sound]) throws -> Project {
    let source: [Sound]
    if case .move = action {
      let ids = Set(input.map(\.id))
      let groups = Set(input.compactMap(\.groupID))
      source =
        input + lanes.filter { !ids.contains($0.id) && $0.groupID.map(groups.contains) == true }
    } else {
      source = input
    }
    let items = source.sorted { $0.at < $1.at }
    guard let first = items.first, let last = items.last else {
      throw failure("Select audio first.")
    }
    let end = items.map(\.end).max() ?? last.end
    let limit = p.duration
    var q = p
    func write(_ original: Sound, _ next: Sound) throws {
      guard original != next else { return }
      try original.validate(next, in: p)
      q.materialize(original)
      if let i = q.sounds.firstIndex(where: { $0.id == next.id }) { q.sounds[i] = next }
    }
    func copy(_ a: Sound, to t: Double) -> Sound {
      var b = a
      b.id = UUID()
      b.sourceID = nil
      b.groupID = nil
      b.locked = nil
      b.muted = isMuted(a)
      b.at = t
      b.name += " copy"
      return b
    }
    switch action {
    case .delete:
      guard !items.contains(where: { $0.protected || p.group($0)?.locked == true }) else {
        throw failure("Unlock selected audio before deleting.")
      }
      let ids = Set(items.map(\.id))
      for a in items { q.materialize(a) }
      q.sounds.removeAll { ids.contains($0.id) }
      if let map = q.beatMap, ids.contains(map.track) { q.beatMap = nil }
      if q.rippleAudio == true { q.ripple(items.map { ($0.at, $0.end) }) }
    case .duplicate, .paste:
      let target: Double
      if case .paste(let t) = action { target = t } else { target = end }
      guard target + (last.at - first.at) < limit else {
        throw failure("There’s no room for this selection. Paste earlier in the video.")
      }
      for a in items { q.sounds.append(copy(a, to: target + (a.at - first.at))) }
    case .loop(let count, let fade):
      let overlap = min(fade, first.duration / 2)
      guard items.count == 1, first.duration > 0, first.end < limit else {
        throw failure("Select one clip ending before the video ends.")
      }
      var cursor = first.end
      var previous = first
      var copies = 0
      while cursor < limit - 0.0005 && copies < (count ?? Int.max) {
        guard copies < 256 else {
          throw failure("Choose a longer clip or fewer repeats (maximum 256).")
        }
        var b = copy(first, to: cursor - overlap)
        b.duration = min(first.duration, limit - b.at)
        if overlap > 0 {
          var outgoing = previous
          outgoing.fadeIn = min(outgoing.fadeIn, outgoing.duration - overlap)
          outgoing.fadeOut = overlap
          try write(previous, outgoing)
          b.fadeIn = overlap
        }
        b.normalize()
        q.sounds.append(b)
        previous = b
        cursor = b.end
        copies += 1
      }
    case .replace(let staged):
      var b = first
      b.file = staged.file
      b.length = staged.length
      b.duration = min(first.duration, staged.duration)
      b.speed = nil
      b.start = 0
      b.duck = first.duck?.map { GainPoint(x: $0.x - first.start, level: $0.level) }
      if !first.keys.isEmpty {
        let finish = first.start + b.duration
        var points = [GainPoint(x: 0, level: first.level(first.start))]
        points += first.keys.filter { $0.x > first.start && $0.x < finish }.map {
          GainPoint(x: $0.x - first.start, level: $0.level)
        }
        points.append(GainPoint(x: b.duration, level: first.level(finish)))
        b.keys = points
      }
      b.normalize()
      try write(first, b)
      if q.beatMap?.track == first.id { q.beatMap = nil }
    default:
      let group = AudioGroup(name: "Group \((p.audioGroups?.count ?? 0)+1)")
      if case .group = action { q.audioGroups = (q.audioGroups ?? []) + [group] }
      var cursor = first.at
      var removed = 0.0
      let gap =
        (end - first.at - items.reduce(0) { $0 + $1.duration }) / Double(max(1, items.count - 1))
      for a in items {
        var b = a
        switch action {
        case .group: b.groupID = group.id
        case .ungroup: b.groupID = nil
        case .mute(let flag): b.muted = flag
        case .volume(let gain): b.volume = gain
        case .lock(let key, let flag): b[keyPath: key] = flag
        case .color(let hue): b.hue = hue
        case .move(let delta):
          b.at += delta
          guard b.at >= -0.000001, b.at < limit else {
            throw failure("Keep every start inside the video.")
          }
          b.at = max(0, b.at)
        case .alignStart: b.at = first.at
        case .alignEnd: b.at = end - a.duration
        case .distribute:
          guard gap >= -0.000001 else {
            throw failure("Spread the outer clips further apart first.")
          }
          b.at = cursor
          cursor += a.duration + gap
        case .closeGaps(let one):
          if !one || removed == 0 { removed += max(0, a.at - cursor) }
          cursor = max(cursor, a.end)
          b.at -= removed
        default: break
        }
        try write(a, b)
      }
    }
    let used = Set(q.sounds.compactMap(\.groupID))
    q.audioGroups?.removeAll { !used.contains($0.id) }
    guard q != p else { throw failure("These clips already match that arrangement.") }
    return q
  }
}
