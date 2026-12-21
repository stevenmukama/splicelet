import AVFoundation
import PhotosUI
import SwiftUI

@MainActor @Observable final class Session {
  var p: Project
  var index = 0
  var position = 0.0
  var playing = false
  var busy = ""
  var error = ""
  var ready = false
  var past = [Project]()
  var future = [Project]()
  var lastChange = Date.distantPast
  let player = AVPlayer()
  var rebuild: Task<Void, Never>?
  init(_ p: Project) { self.p = p }
  var clip: Clip { p.clips[index] }
  var previewStop: Double?
  func previewBoundary(_ sound: Sound, left: Bool) {
    if previewStop != nil {
      pause()
      return
    }
    guard ready else { return }
    pause()
    let end = min(sound.end, p.duration)
    let start = left ? sound.at : max(sound.at, end - 0.85)
    guard end > start else { return }
    seek(start)
    followPlayhead()
    previewStop = min(end, start + 0.85)
    player.play()
    playing = true
  }
  func pause() {
    previewStop = nil
    loopRange = nil
    player.pause()
    playing = false
  }
  func prepare() {
    pause()
    ready = false
    rebuild?.cancel()
    let project = previewProject()
    rebuild = Task {
      do {
        try await Task.sleep(for: .milliseconds(110))
        let edit = try await Edit.make(project, 540)
        try Task.checkCancellation()
        player.replaceCurrentItem(with: edit.item())
        seek(position)
        ready = true
      } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
  }
  func seek(_ t: Double) {
    position = min(max(0, t), max(0, p.duration - 0.034))
    player.seek(to: time(position), toleranceBefore: .zero, toleranceAfter: .zero)
  }
  func select(_ i: Int) {
    pause()
    index = i
    seek(p.offset(i) + p.overlap(i))
    lastChange = .distantPast
  }
  func followPlayhead() {
    var t = 0.0
    for (i, c) in p.clips.enumerated() {
      t -= p.overlap(i)
      if position < t + c.duration - (i + 1 < p.clips.count ? p.overlap(i + 1) / 2 : 0) {
        index = i
        return
      }
      t += c.duration
    }
    index = p.clips.count - 1
  }
  func toggle() {
    if playing {
      pause()
      return
    }
    if position >= p.duration - 0.06 { seek(0) }
    player.play()
    playing = true
  }
  func tick() {
    if player.currentItem?.status == .failed && ready {
      error = player.currentItem?.error?.localizedDescription ?? "Preview failed."
      ready = false
      pause()
    }
    guard playing else { return }
    let t = player.currentTime().seconds
    if t.isFinite {
      position = max(0, t)
      followPlayhead()
    }
    if let stop = previewStop, position >= stop - 0.015 {
      pause()
      seek(stop)
      followPlayhead()
      return
    }
    if let range = loopRange, position >= range.upperBound - 0.015 {
      seek(range.lowerBound)
      player.play()
      return
    }
    if position >= p.duration - 0.02 || player.timeControlStatus == .paused { pause() }
  }
  func apply(
    _ project: Project, _ i: Int, jump: Bool = true, merge: Bool = false, alreadySaved: Bool = false
  ) {
    guard project != p else { return }
    if !merge || Date().timeIntervalSince(lastChange) > 0.45 {
      past.append(p)
      if past.count > 50 { past.removeFirst() }
    }
    lastChange = merge ? Date() : .distantPast
    future = []
    restore(project, i, jump, alreadySaved: alreadySaved)
  }
  func restore(_ project: Project, _ i: Int, _ jump: Bool, alreadySaved: Bool = false) {
    func exists(_ id: UUID) -> Bool {
      project.sounds.contains(where: { $0.id == id })
        || project.clips.contains(where: { $0.id == id && $0.detached != true })
    }
    selectedSounds = selectedSounds.filter(exists)
    if let selectedSound, !exists(selectedSound) { self.selectedSound = nil }
    if let soloID, !exists(soloID) { self.soloID = nil }
    p = project
    index = min(i, p.clips.count - 1)
    if !alreadySaved { p.updated = Date() }
    if jump { position = p.offset(index) + p.overlap(index) }
    if !alreadySaved { do { try p.save() } catch { self.error = error.localizedDescription } }
    prepare()
  }
  func undo() {
    if let a = past.popLast() {
      lastChange = .distantPast
      future.append(p)
      restore(a, index, true)
    }
  }
  func redo() {
    if let a = future.popLast() {
      lastChange = .distantPast
      past.append(p)
      restore(a, index, true)
    }
  }
  func binding<T>(_ key: WritableKeyPath<Clip, T>) -> Binding<T> {
    Binding(
      get: { self.clip[keyPath: key] },
      set: { value in
        var q = self.p
        q.clips[self.index][keyPath: key] = value
        self.apply(q, self.index, jump: false, merge: true)
      })
  }
  func change(_ block: (inout Clip) -> Void) {
    var q = p
    block(&q.clips[index])
    apply(q, index, jump: false)
  }
  func move(_ delta: Int) {
    var q = p
    let j = index + delta
    guard q.clips.indices.contains(j) else { return }
    q.clips.swapAt(index, j)
    apply(q, j)
  }
  func duplicate() {
    var q = p
    var c = clip
    c.id = UUID()
    q.clips.insert(c, at: index + 1)
    apply(q, index + 1)
  }
  func remove() {
    guard p.clips.count > 1 else { return }
    var q = p
    q.clips.remove(at: index)
    apply(q, min(index, q.clips.count - 1))
  }
  func split() {
    let at = clip.start + (position - p.offset(index)) * clip.rate
    guard at - clip.start >= 0.1, clip.end - at >= 0.1 else {
      error = "Move the playhead inside the selected clip, away from its edges."
      return
    }
    var q = p
    var left = clip
    var right = clip
    left.audioOut = nil
    right.audioIn = nil
    left.end = at
    left.transition = .cut
    right.start = at
    right.id = UUID()
    let ratio = (at - clip.start) / (clip.end - clip.start)
    left.appear = min(1, clip.appear / ratio)
    left.disappear = min(1, clip.disappear / ratio)
    right.appear = max(0, (clip.appear - ratio) / (1 - ratio))
    right.disappear = max(0, (clip.disappear - ratio) / (1 - ratio))
    if left.appear >= left.disappear {
      left.title = ""
      left.appear = 0
      left.disappear = 1
    }
    if right.appear >= right.disappear {
      right.title = ""
      right.appear = 0
      right.disappear = 1
    }
    q.clips[index] = left
    q.clips.insert(right, at: index + 1)
    apply(q, index + 1)
  }
  var recorder: AVAudioRecorder?
  var recordingStart = 0.0
  var audioRanges = [String: CMTimeRange]()
  var loopRange: ClosedRange<Double>?
  var clipboard: Sound? { didSet { extraCopies = [] } }
  var volumePattern: Sound?
  var extraCopies = [Sound]()
  var soloID: UUID?
  var snapBeats = true
  var beatGuide: Double?
  var snapping = true
  var showCaptions = false
  var audioNotice = ""
  var pickAudioVideo = false
  var selectedSound: UUID?
  var selectedSounds: Set<UUID> = []
}
