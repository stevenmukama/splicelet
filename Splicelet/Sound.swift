import AVFoundation
import SwiftUI

struct Sound: Identifiable, Codable, Equatable {
  var id = UUID()
  var file: String, name: String, length: Double
  var at = 0.0, start = 0.0, duration: Double, volume = 0.55, fadeIn = 0.0, fadeOut = 0.0,
    muted = false
  var automation: [GainPoint]?, locked: Bool?
  var speed: Double?, sourceID: UUID?
  var end: Double { at + duration }
  static func read(_ url: URL, file: String, at: Double, limit: Double) async throws -> Sound {
    guard let a = try await AVURLAsset(url: url).loadTracks(withMediaType: .audio).first else {
      throw failure("This file has no playable audio.")
    }
    let length = try await a.load(.timeRange).duration.seconds
    guard length.isFinite, length > 0.04 else { throw failure("Choose a longer recording.") }
    return Sound(
      file: file, name: url.deletingPathExtension().lastPathComponent, length: length, at: at,
      duration: min(length, limit - at))
  }
  func insert(_ project: Project, into asset: AVMutableComposition, until cursor: CMTime)
    async throws -> AVAudioMixInputParameters?
  {
    guard !muted, volume > 0, at < cursor.seconds else { return nil }
    let src = AVURLAsset(url: project.folder.appendingPathComponent(file))
    guard let a = try await src.loadTracks(withMediaType: .audio).first else {
      throw failure("Missing audio: " + name)
    }
    let r = try await a.load(.timeRange)
    let t = time(at)
    let rate = speed ?? 1
    let offset = time(start * rate)
    let len = min(time(duration), cursor - t, time((r.duration - offset).seconds / rate))
    guard len.seconds > 0,
      let dest = asset.addMutableTrack(
        withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
    else { return nil }
    let sourceLength = min(r.duration - offset, time(len.seconds * rate))
    guard sourceLength.seconds > 0 else { return nil }
    try dest.insertTimeRange(.init(start: r.start + offset, duration: sourceLength), of: a, at: t)
    if sourceLength != len {
      dest.scaleTimeRange(.init(start: t, duration: sourceLength), toDuration: len)
    }
    let m = AVMutableAudioMixInputParameters(track: dest)
    envelope(m, t, len)
    return m
  }
  mutating func normalize() {
    duration = max(0.001, min(duration, length - start))
    fadeIn = min(duration, fadeIn)
    fadeOut = min(duration - fadeIn, fadeOut)
  }
}
extension Session {
  var active: Sound? {
    lanes.first(where: { $0.id == selectedSound }) ?? lanes.first(where: { $0.id == clip.id })
      ?? lanes.first
  }
  func upgradeMusic() async {
    guard let old = p.music else { return }
    do {
      var a = try await Sound.read(
        p.folder.appendingPathComponent(old), file: old, at: 0, limit: p.duration)
      guard p.music == old else { return }
      a.name = "Music"
      a.volume = p.musicVolume
      p.sounds.insert(a, at: 0)
      p.music = nil
      try p.save()
      prepare()
    } catch { self.error = error.localizedDescription }
  }
  func addSounds(_ urls: [URL]) async throws {
    busy = "Adding audio…"
    defer { busy = "" }
    var q = p
    let at = min(position, max(0, p.duration - 0.1))
    var copied = [URL]()
    do {
      for url in urls {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let file = UUID().uuidString + "." + url.pathExtension
        let dest = q.folder.appendingPathComponent(file)
        try await Task.detached { try files.copyItem(at: url, to: dest) }.value
        copied.append(dest)
        var a = try await Sound.read(dest, file: file, at: at, limit: q.duration)
        a.name = url.deletingPathExtension().lastPathComponent
        q.sounds.append(a)
      }
    } catch {
      for u in copied { try? files.removeItem(at: u) }
      throw error
    }
    selectedSound = q.sounds.last?.id
    apply(q, index, jump: false)
  }
  func update(_ a: Sound, merge: Bool = false) {
    var q = p
    if isLinked(a), let original = lanes.first(where: { $0.id == a.id }),
      let i = q.clips.firstIndex(where: { $0.id == a.id })
    {
      if a.start == original.start && a.duration == original.duration && a.at == original.at
        && a.keys.isEmpty && a.locked != true && a.name == original.name && a.file == original.file
        && a.speed == original.speed
      {
        q.clips[i].volume = a.volume
        q.clips[i].silent = a.muted
        if a.fadeIn != original.fadeIn { q.clips[i].audioIn = a.fadeIn }
        if a.fadeOut != original.fadeOut { q.clips[i].audioOut = a.fadeOut }
        apply(q, index, jump: false, merge: merge)
        return
      }
      q.materialize(a)
    }
    guard let i = q.sounds.firstIndex(where: { $0.id == a.id }) else { return }
    q.sounds[i] = a
    q.sounds[i].normalize()
    apply(q, index, jump: false, merge: merge)
  }
  func splitSound() {
    guard var a = active else { return }
    var q = p
    q.materialize(a)
    guard let i = q.sounds.firstIndex(where: { $0.id == a.id }) else { return }
    let left = position - a.at
    guard left > 0.04, a.duration - left > 0.04 else {
      error = "Place the playhead inside the selected audio."
      return
    }
    var b = a
    b.id = UUID()
    b.at = position
    b.start += left
    b.duration -= left
    b.fadeIn = 0
    b.normalize()
    a.duration = left
    a.fadeOut = 0
    a.normalize()
    q.sounds[i] = a
    q.sounds.insert(b, at: i + 1)
    selectedSound = b.id
    apply(q, index, jump: false)
  }
}
