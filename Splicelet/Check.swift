#if DEBUG
  import SwiftUI
  import AVFoundation
  extension Studio {
    @MainActor func verify() async {
      if CommandLine.arguments.contains("-speechTest") {
        await speechCheck()
        return
      }
      guard CommandLine.arguments.contains("-checkEdit") else { return }
      let report = root.appendingPathComponent("check.txt")
      func log(_ s: String) { try? Data(s.utf8).write(to: report, options: .atomic) }
      do {
        log("Creating demo")
        let p = try await sample()
        if CommandLine.arguments.contains("-captionTest") {
          try await captionCheck(p, log)
          return
        }
        if !CommandLine.arguments.contains("-mixUI") { current = p }
        var q = p
        q.clips[0].typeStyle = Lettering(face: "Rounded", box: true, outline: true, spacing: 0.05)
        q.clips[0].look = "Honey"
        q.clips[0].strength = 0.7
        q.clips[0].rate = 1.5
        q.clips[1].look = "Mono"
        q.clips[1].start = 0.25
        let session = Session(q)
        session.position = 1
        session.split()
        guard session.p.clips.count == 3 else { throw failure("Split") }
        session.undo()
        guard session.p == q || session.p.clips == q.clips else { throw failure("Undo") }
        session.redo()
        guard session.p.clips.count == 3 else { throw failure("Redo") }
        try p.save()
        if CommandLine.arguments.contains("-precision") {
          try await audioTests(q, log)
          return
        }
        log("Exporting")
        let u = try await Media.export(q, 720)
        let a = AVURLAsset(url: u)
        let d = try await a.load(.duration)
        let g = AVAssetImageGenerator(asset: a)
        g.requestedTimeToleranceBefore = .zero
        g.requestedTimeToleranceAfter = .zero
        for t in [0.5, 1.8, 3.0] {
          let frame = try await g.image(at: time(t)).image
          guard frame.width == 720, frame.height == 1280 else {
            throw failure("Dimensions \(frame.width) x \(frame.height)")
          }
          try UIImage(cgImage: frame).jpegData(compressionQuality: 0.8)?.write(
            to: root.appendingPathComponent("frame\(t).jpg"))
        }
        guard abs(d.seconds - q.duration) < 0.04 else { throw failure("Wrong duration") }
        log("Checking audio and 1080p")
        let sound = p.folder.appendingPathComponent("test.caf")
        do {
          let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
          let file = try AVAudioFile(forWriting: sound, settings: format.settings)
          let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100)!
          buf.frameLength = 44100
          for i in 0..<44100 { buf.floatChannelData![0][i] = 0.08 * sin(Float(i) * 0.063) }
          try file.write(from: buf)
        }
        q.music = sound.lastPathComponent
        let legacy = Session(q)
        await legacy.upgradeMusic()
        guard legacy.p.music == nil, legacy.p.sounds.count == 1 else { throw failure("Migration") }
        q = legacy.p
        q.sounds[0].name = "Opening"
        q.sounds[0].fadeIn = 0.12
        q.sounds[0].fadeOut = 0.1
        q.sounds.append(
          Sound(
            file: sound.lastPathComponent, name: "Accent", length: 1, at: 0.6, start: 0.1,
            duration: 0.8, volume: 0.25))
        let check = Session(q)
        check.position = 0.45
        check.splitSound()
        guard check.p.sounds.count == 3, abs(check.p.sounds[1].start - 0.45) < 0.001 else {
          throw failure("Audio split")
        }
        check.undo()
        guard check.p.sounds == q.sounds else { throw failure("Audio undo") }
        try q.save()
        guard
          try JSONDecoder().decode(Project.self, from: Data(contentsOf: q.json)).sounds == q.sounds
        else { throw failure("Saved tracks") }
        let wave = await peaks(sound)
        guard wave.max() ?? 0 > 0 else { throw failure("Waveform") }

        let prepared = try await Edit.make(q, 540)
        let tracks = try await prepared.asset.loadTracks(withMediaType: .audio)
        guard tracks.count == 2 else { throw failure("Layering") }
        for name in Clip.looks {
          let ci = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 24, height: 24))
          guard CIContext().createCGImage(ci.filtered(name, 0.7), from: ci.extent) != nil else {
            throw failure(name)
          }
        }
        q.canvas = .wide
        q.clips[0].fill = true
        let full = try await Media.export(q, 1080)
        let movie = AVURLAsset(url: full)
        guard try await !movie.loadTracks(withMediaType: .audio).isEmpty else {
          throw failure("Missing audio")
        }
        let still = try await AVAssetImageGenerator(asset: movie).image(at: time(1)).image
        guard still.width == 1920, still.height == 1080 else {
          throw failure("Wrong full HD dimensions")
        }
        log("Testing Photos and Files audio extraction")
        try await checkAudioImports(project: q, movie: full, silentMovie: u)
        q.music = nil
        q.sounds = []
        q.clips = [Clip(file: full.lastPathComponent, length: 4.3, end: 4.3)]
        try files.moveItem(at: full, to: p.folder.appendingPathComponent(full.lastPathComponent))
        q.clips[0].rate = 1.25
        log("Validating video audio")
        let source = Session(q)
        await source.discoverAudio()
        guard var original = source.active, source.lanes.count == 1, source.isLinked(original)
        else { throw failure("Source lane") }
        let embedded = await peaks(q.folder.appendingPathComponent(original.file))
        guard embedded.max() ?? 0 > 0 else { throw failure("Video waveform") }
        original.fadeIn = 0.04
        original.volume = 0.8
        source.update(original)
        guard source.p.clips[0].volume == 0.8, source.p.sounds.isEmpty else {
          throw failure("Linked volume")
        }
        source.position = 0.4
        source.splitSound()
        guard source.lanes.count == 2, source.p.clips[0].detached == true else {
          throw failure("Split original")
        }
        let splitEdit = try await Edit.make(source.p, 540)
        guard try await splitEdit.asset.loadTracks(withMediaType: .audio).count == 2 else {
          throw failure("Doubled sound")
        }
        source.deleteSound(source.lanes[0])
        guard source.lanes.count == 1 else { throw failure("Delete split") }
        source.resetAudio(q.clips[0].id)
        guard source.lanes.count == 1, source.p.sounds.isEmpty else { throw failure("Restore") }
        source.detach(source.lanes[0])
        let separate = try await Edit.make(source.p, 540)
        guard try await separate.asset.loadTracks(withMediaType: .audio).count == 1 else {
          throw failure("Detach")
        }
        source.deleteSound(source.lanes[0])
        let silent = try await Edit.make(source.p, 540)
        guard try await silent.asset.loadTracks(withMediaType: .audio).isEmpty else {
          throw failure("Deleted audio returned")
        }
        source.undo()
        guard source.lanes.count == 1 else { throw failure("Undo detach delete") }
        try q.save()
        if CommandLine.arguments.contains("-mixUI") { current = q }
        let mixed = try await Media.export(source.p, 720)
        guard try await !AVURLAsset(url: mixed).loadTracks(withMediaType: .audio).isEmpty else {
          throw failure("Lost clip audio")
        }
        log(
          "PASS 720x1280 duration \(d.seconds), 1920x1080, Photos and Files extraction, rollback, layering, migration, split, undo, waveform, all looks, source waveform, split, detach, restore, mute and speed-adjusted audio"
        )
      } catch { log("FAIL \(error as NSError)") }
    }
  }
#endif
