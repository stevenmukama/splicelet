import AVFoundation
import SwiftUI

struct Tone: Equatable {
  var bass = 0.0, mid = 0.0, treble = 0.0, pitch = 0.0, rate = 1.0, reverse = false, gate = false,
    normalize = false
  var cleanup = 0.0, presence = 0.0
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
      try? files.removeItem(at: url)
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
    var floor: Float = 0
    if tone.cleanup > 0 {
      let levels = try await MixFrame.scan(a, folder: folder).map(\.rms).filter { $0 > 0.00005 }
        .sorted()
      if let loud = levels.last {
        floor = Float(min(0.04, loud * 0.18, levels[levels.count / 5] * 1.8))
      }
    }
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
      let amount = Float(tone.cleanup)
      let voice = Float(tone.presence)
      let cutoff = Float(exp(-2 * Double.pi * (45 + tone.cleanup * 60) / fmt.sampleRate))
      var low = Array(repeating: Float(0), count: channels)
      var power: Float = 0
      let smoothing = Float(1 - exp(-1 / (fmt.sampleRate * 0.008)))
      var reduction: Float = 1
      let release = Float(1 - exp(-1 / (fmt.sampleRate * 0.08)))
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
          for c in 0..<channels {
            if amount > 0 {
              low[c] += (1 - cutoff) * (d[c][k] - low[c])
              d[c][k] -= amount * low[c]
            }
            peak = max(peak, abs(d[c][k]))
          }
          if amount > 0 || voice > 0 {
            power += smoothing * (peak * peak - power)
            let rms = sqrt(max(0, power))
            let ratio = min(1, rms / max(0.0001, floor * 1.6))
            let target = 1 - amount * 0.94 * (1 - ratio * ratio)
            reduction += (target - reduction) * (target > reduction ? smoothing * 4 : release)
            // Linked channels keep the stereo image stable as speech changes level.
            let compression = pow(max(1, rms / 0.13), -0.6 * voice)
            peak *= reduction * compression
            for c in 0..<channels { d[c][k] *= reduction * compression * (1 + voice * 0.45) }
          }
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
    pitch.bypass = tone.pitch == 0 && tone.rate == 1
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
    var keep = false
    defer { if !keep { try? files.removeItem(at: dest) } }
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
          if tone.presence > 0 || tone.cleanup > 0, let data = buffer.floatChannelData {
            for c in 0..<channels {
              for i in 0..<Int(buffer.frameLength) {
                let sample = data[c][i]
                if abs(sample) > 0.85 {
                  let soft = 0.85 + 0.13 * tanh((abs(sample) - 0.85) / 0.13)
                  data[c][i] = sample < 0 ? -soft : soft
                }
              }
            }
          }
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
    b.duration = min(b.length, a.duration / tone.rate)
    b.keyCurve = a.keyCurve
    b.incoming = a.incoming
    b.outgoing = a.outgoing
    b.duck = a.duck?.map { GainPoint(x: ($0.x - a.start) / tone.rate, level: $0.level) }
    b.volume = tone.normalize ? 1 : a.volume
    b.muted = a.muted
    b.sourceID = a.sourceID
    b.groupID = a.groupID
    b.hue = a.hue
    b.positionLocked = a.positionLocked
    b.volumeLocked = a.volumeLocked
    b.fadeIn = a.fadeIn / tone.rate
    b.fadeOut = a.fadeOut / tone.rate
    b.keys = a.keys.map { GainPoint(x: ($0.x - a.start) / tone.rate, level: $0.level) }
    b.normalize()
    keep = true
    return b
  }
}
extension Session {
  func applyEffects(_ a: Sound, _ tone: Tone) async {
    pause()
    guard !a.protected else {
      error = "Unlock this clip before rendering effects."
      return
    }
    busy = "Processing audio…"
    defer { busy = "" }
    do {
      let b = try await AudioFiles.process(a, folder: p.folder, tone: tone)
      commit(b)
    } catch { self.error = error.localizedDescription }
  }
}
