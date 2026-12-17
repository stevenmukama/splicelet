import AVFoundation
import PhotosUI
import SwiftUI

struct Tone: Equatable {
  var bass = 0.0, mid = 0.0, treble = 0.0, pitch = 0.0, rate = 1.0, reverse = false, gate = false,
    normalize = false
}
enum AudioFiles {
  static func m4a(_ asset: AVAsset, mix: AVAudioMix? = nil, range: CMTimeRange? = nil) async throws
    -> URL
  {
    guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A),
      try await !asset.loadTracks(withMediaType: .audio).isEmpty
    else { throw failure("No audio to export.") }
    let url = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
    session.outputURL = url
    session.outputFileType = .m4a
    session.audioMix = mix
    if let range { session.timeRange = range }
    await session.export()
    guard session.status == .completed else {
      throw session.error ?? failure("Could not export audio.")
    }
    return url
  }
  static func process(_ a: Sound, folder: URL, tone: Tone) async throws -> Sound {
    let source = AVURLAsset(url: folder.appendingPathComponent(a.file))
    guard let track = try await source.loadTracks(withMediaType: .audio).first else {
      throw failure("No source audio.")
    }
    let tr = try await track.load(.timeRange)
    let rate = a.speed ?? 1
    let range = CMTimeRange(
      start: tr.start + time(a.start * rate), duration: time(a.duration * rate))
    let extracted = try await m4a(source, range: CMTimeRangeGetIntersection(range, otherRange: tr))
    defer { try? files.removeItem(at: extracted) }
    let input = try AVAudioFile(forReading: extracted)
    let fmt = input.processingFormat
    let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".caf")
    defer { try? files.removeItem(at: temp) }
    guard let buffer = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: 4096) else {
      throw failure("Audio format unavailable.")
    }
    let channels = Int(fmt.channelCount)
    var gain: Float = 1
    if tone.normalize {
      var peak: Float = 0
      while input.framePosition < input.length {
        try input.read(into: buffer)
        guard buffer.frameLength > 0, let d = buffer.floatChannelData else { break }
        for c in 0..<channels {
          for k in 0..<Int(buffer.frameLength) { peak = max(peak, abs(d[c][k])) }
        }
      }
      gain = min(12, 0.94 / max(peak, 0.001))
      input.framePosition = 0
    }
    do {
      let writer = try AVAudioFile(forWriting: temp, settings: fmt.settings)
      var done: Int64 = 0
      var level: Float = 0
      while done < input.length {
        try Task.checkCancellation()
        let n = min(4096, input.length - done)
        if tone.reverse { input.framePosition = input.length - done - n }
        try input.read(into: buffer, frameCount: AVAudioFrameCount(n))
        let count = Int(buffer.frameLength)
        guard count > 0, let d = buffer.floatChannelData else { break }
        if tone.reverse {
          for c in 0..<channels {
            for k in 0..<(count / 2) {
              let v = d[c][k]
              d[c][k] = d[c][count - 1 - k]
              d[c][count - 1 - k] = v
            }
          }
        }
        for k in 0..<count {
          var peak: Float = 0
          for c in 0..<channels { peak = max(peak, abs(d[c][k])) }
          level = max(peak, level * 0.9995)
          let factor = gain * (tone.gate ? min(1, level / 0.02) : 1)
          for c in 0..<channels { d[c][k] *= factor }
        }
        try writer.write(from: buffer)
        done += Int64(count)
      }
    }
    let pcm = try AVAudioFile(forReading: temp)
    let engine = AVAudioEngine()
    let node = AVAudioPlayerNode()
    let eq = AVAudioUnitEQ(numberOfBands: 3)
    let pitch = AVAudioUnitTimePitch()
    engine.attach(node)
    engine.attach(eq)
    engine.attach(pitch)
    for i in 0..<3 {
      let b = eq.bands[i]
      b.filterType = [AVAudioUnitEQFilterType.lowShelf, .parametric, .highShelf][i]
      b.frequency = [150, 1600, 6200][i]
      b.bandwidth = 1.5
      b.gain = Float([tone.bass, tone.mid, tone.treble][i])
      b.bypass = false
    }
    pitch.pitch = Float(tone.pitch * 100)
    pitch.rate = Float(tone.rate)
    engine.connect(node, to: eq, format: fmt)
    engine.connect(eq, to: pitch, format: fmt)
    engine.connect(pitch, to: engine.mainMixerNode, format: fmt)
    try engine.enableManualRenderingMode(.offline, format: fmt, maximumFrameCount: 4096)
    node.scheduleFile(pcm, at: nil, completionHandler: nil)
    try engine.start()
    node.play()
    defer { engine.stop() }
    let file = UUID().uuidString + ".m4a"
    let dest = folder.appendingPathComponent(file)
    do {
      let out = try AVAudioFile(
        forWriting: dest,
        settings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: fmt.sampleRate,
          AVNumberOfChannelsKey: channels, AVEncoderBitRateKey: 128000,
        ])
      let total = Int64(Double(pcm.length) / tone.rate)
      var stalls = 0
      while engine.manualRenderingSampleTime < total {
        try Task.checkCancellation()
        let n = AVAudioFrameCount(min(4096, total - engine.manualRenderingSampleTime))
        let status = try engine.renderOffline(n, to: buffer)
        if status == .success && buffer.frameLength > 0 {
          try out.write(from: buffer)
          stalls = 0
        } else {
          stalls += 1
          if stalls > 8 { throw failure("Audio effect could not be rendered.") }
        }
      }
    }
    var b = try await Sound.read(dest, file: file, at: 0, limit: Double.greatestFiniteMagnitude)
    b.id = a.id
    b.name = a.name
    b.at = a.at
    b.speed = rate
    b.length /= rate
    b.duration = b.length
    b.volume = tone.normalize ? 1 : a.volume
    b.muted = a.muted
    b.sourceID = a.sourceID
    b.fadeIn = a.fadeIn / tone.rate
    b.fadeOut = a.fadeOut / tone.rate
    b.keys = a.keys.map { GainPoint(x: ($0.x - a.start) / tone.rate, level: $0.level) }
    b.normalize()
    return b
  }
}
extension Session {
  func applyEffects(_ a: Sound, _ tone: Tone) async {
    pause()
    busy = "Processing audio…"
    defer { busy = "" }
    do {
      let b = try await AudioFiles.process(a, folder: p.folder, tone: tone)
      commit(b)
    } catch { self.error = error.localizedDescription }
  }
  func extract(_ item: PhotosPickerItem) async {
    pause()
    busy = "Extracting audio…"
    defer { busy = "" }
    do {
      guard let movie = try await item.loadTransferable(type: Movie.self) else {
        throw failure("Cannot open video.")
      }
      defer { try? files.removeItem(at: movie.url) }
      let audio = try await AudioFiles.m4a(AVURLAsset(url: movie.url))
      defer { try? files.removeItem(at: audio) }
      try await addSounds([audio])
      if let i = p.sounds.indices.last {
        p.sounds[i].name = "Extracted audio"
        try p.save()
      }
    } catch { self.error = error.localizedDescription }
  }
}
