import AVFoundation
import SwiftUI

extension Project {
  func original(_ i: Int, range: CMTimeRange) -> Sound? {
    let c = clips[i]
    guard c.detached != true else { return nil }
    let valid = CMTimeRangeGetIntersection(
      .init(start: time(c.start), end: time(c.end)), otherRange: range)
    guard valid.duration.seconds > 0, range.duration.seconds.isFinite else { return nil }
    let start = (valid.start - range.start).seconds / c.rate
    let at = offset(i) + (valid.start - time(c.start)).seconds / c.rate
    var a = Sound(
      id: c.id, file: c.file, name: "Video \(i+1)", length: range.duration.seconds / c.rate, at: at,
      start: start, duration: valid.duration.seconds / c.rate, volume: c.volume,
      fadeIn: c.audioIn ?? overlap(i),
      fadeOut: c.audioOut ?? (i + 1 < clips.count ? overlap(i + 1) : 0), muted: c.silent ?? false)
    a.speed = c.rate
    a.sourceID = c.id
    a.normalize()
    return a
  }
  mutating func materialize(_ a: Sound) {
    guard let i = clips.firstIndex(where: { $0.id == a.id }), clips[i].detached != true else {
      return
    }
    clips[i].detached = true
    sounds.insert(a, at: 0)
  }
}

extension Session {
  func discoverAudio() async {
    for file in Set(p.clips.map(\.file)) where audioRanges[file] == nil {
      do {
        let source = AVURLAsset(url: p.folder.appendingPathComponent(file))
        if let track = try await source.loadTracks(withMediaType: .audio).first {
          audioRanges[file] = try await track.load(.timeRange)
        } else {
          audioRanges[file] = .invalid
        }
      } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }
  }
  var lanes: [Sound] {
    p.clips.indices.compactMap { i in
      guard let range = audioRanges[p.clips[i].file], range.isValid else { return nil }
      return p.original(i, range: range)
    }
      + p.sounds.map { sound in
        guard let group = sound.groupID,
          let groupInfo = (p.audioGroups ?? []).first(where: { $0.id == group })
        else { return sound }
        var result = sound
        if groupInfo.locked { result.locked = true }
        return result
      }
  }
  func isLinked(_ a: Sound) -> Bool { p.clips.contains { $0.id == a.id && $0.detached != true } }
  func detach(_ a: Sound) {
    var q = p
    q.materialize(a)
    selectedSound = a.id
    apply(q, index, jump: false)
  }
  func deleteSound(_ a: Sound) {
    do {
      let next = try arrange(.delete, [a])
      apply(next, index, jump: false)
      selectedSound = nil
    } catch { self.error = error.localizedDescription }
  }
  func resetAudio(_ id: UUID) {
    guard let i = p.clips.firstIndex(where: { $0.id == id }) else { return }
    guard !lanes.contains(where: { $0.sourceID == id && $0.protected }) else {
      error = "Unlock audio before resetting."
      return
    }
    var q = p
    q.sounds.removeAll { $0.sourceID == id }
    q.clips[i].detached = nil
    q.clips[i].volume = 1
    q.clips[i].silent = nil
    q.clips[i].audioIn = nil
    q.clips[i].audioOut = nil
    selectedSound = id
    apply(q, i)
  }
  func balance() async {
    pause()
    busy = "Balancing audio…"
    defer { busy = "" }
    var q = p
    let audible = lanes.filter { !isMuted($0) && $0.volume > 0 && $0.at < p.duration }
    var levels = [String: [Float]]()
    var changed = false
    for a in audible where a.locked != true && a.volumeLocked != true {
      if levels[a.file] == nil {
        levels[a.file] = await waveform(p.folder.appendingPathComponent(a.file))
      }
      guard let values = levels[a.file], !values.isEmpty else { continue }
      let low = max(0, min(values.count - 1, Int(a.start / a.length * Double(values.count))))
      let high = min(
        values.count,
        max(low + 1, Int(ceil((a.start + a.duration) / a.length * Double(values.count)))))
      let sorted = values[low..<high].filter { $0 > 0.001 }.sorted()
      guard !sorted.isEmpty else { continue }
      let peak = Double(sorted[Int(Double(sorted.count - 1) * 0.95)])
      let simultaneous = audible.filter { $0.at < a.end && $0.end > a.at }
      let maxCount =
        simultaneous.map { x in simultaneous.filter { $0.at <= x.at && $0.end > x.at }.count }.max()
        ?? 1
      let gain = min(1, 0.72 / (peak * Double(max(1, maxCount))))
      if isLinked(a), let i = q.clips.firstIndex(where: { $0.id == a.id }) {
        q.clips[i].volume = gain
      } else if let i = q.sounds.firstIndex(where: { $0.id == a.id }) {
        q.sounds[i].volume = gain
      }
      changed = true
    }
    if changed { apply(q, index, jump: false) } else { error = "No audible tracks to balance." }
  }
}

// Decode in small blocks so video containers and standalone audio share the same waveform path.
func waveform(_ url: URL) async -> [Float] {
  let asset = AVURLAsset(url: url)
  do {
    guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
    let duration = try await track.load(.timeRange).duration.seconds
    guard duration.isFinite, duration > 0 else { return [] }
    let count = Int(min(24000, max(128, duration * 100)))
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(
      track: track,
      outputSettings: [
        AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true,
        AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
        AVLinearPCMIsBigEndianKey: false,
      ])
    guard reader.canAdd(output) else { return [] }
    reader.add(output)
    guard reader.startReading() else { return [] }
    var values = [Float](repeating: 0, count: count)
    var frame = 0
    while let sample = output.copyNextSampleBuffer() {
      if Task.isCancelled {
        reader.cancelReading()
        return []
      }
      guard let block = CMSampleBufferGetDataBuffer(sample),
        let desc = CMSampleBufferGetFormatDescription(sample),
        let fmt = CMAudioFormatDescriptionGetStreamBasicDescription(desc)?.pointee
      else { continue }
      let bytes = CMBlockBufferGetDataLength(block)
      var samples = [Float](repeating: 0, count: bytes / 4)
      guard bytes > 0, bytes % 4 == 0,
        samples.withUnsafeMutableBytes({ buf in
          CMBlockBufferCopyDataBytes(
            block, atOffset: 0, dataLength: bytes, destination: buf.baseAddress!)
        }) == noErr
      else { continue }
      let channels = max(1, Int(fmt.mChannelsPerFrame))
      let scale = Double(count) / (duration * fmt.mSampleRate)
      for k in stride(from: 0, to: samples.count / channels, by: 3) {
        let bin = min(count - 1, Int(Double(frame + k) * scale))
        for ch in 0..<channels { values[bin] = max(values[bin], abs(samples[k * channels + ch])) }
      }
      frame += samples.count / channels
    }
    return values
  } catch { return [] }
}

extension Session {
  func beginVoiceover() async {
    pause()
    guard ready, recorder == nil else { return }
    busy = "Preparing microphone…"
    defer { busy = "" }
    guard await AVAudioApplication.requestRecordPermission() else {
      error = "Allow microphone access in Settings to record narration."
      return
    }
    let audio = AVAudioSession.sharedInstance()
    do {
      try audio.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
      try audio.setActive(true)
      let url = p.folder.appendingPathComponent(UUID().uuidString + ".m4a")
      let input = try AVAudioRecorder(
        url: url,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
          AVEncoderBitRateKey: 96000,
        ])
      if p.duration - position < 0.2 { seek(0) }
      guard input.prepareToRecord() else { throw failure("Microphone unavailable.") }
      recordingStart = position
      player.isMuted = true
      guard input.record(forDuration: p.duration - position) else {
        throw failure("Unable to start recording.")
      }
      recorder = input
      player.play()
      playing = true
    } catch {
      player.isMuted = false
      try? audio.setCategory(.playback)
      self.error = error.localizedDescription
    }
  }
  func endVoiceover(discard: Bool = false) {
    guard let input = recorder else { return }
    let url = input.url
    let at = recordingStart
    recorder = nil
    pause()
    input.stop()
    player.isMuted = false
    try? AVAudioSession.sharedInstance().setCategory(.playback)
    if discard {
      try? files.removeItem(at: url)
      return
    }
    busy = "Saving voiceover…"
    Task {
      defer { busy = "" }
      do {
        var a = try await Sound.read(url, file: url.lastPathComponent, at: at, limit: p.duration)
        a.name = "Voiceover"
        a.volume = 1
        var q = p
        q.sounds.append(a)
        soloID = nil
        selectedSound = a.id
        position = at
        apply(q, index, jump: false)
      } catch { self.error = error.localizedDescription }
    }
  }
}
