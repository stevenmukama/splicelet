#if DEBUG
  import AVFoundation
  import SwiftUI
  import UniformTypeIdentifiers

  extension Studio {
    @MainActor func checkAudioImports(project: Project, movie: URL, silentMovie: URL) async throws {
      let s = Session(project)
      s.position = 0.35
      s.soloID = project.sounds.first?.id
      let provider = NSItemProvider()
      provider.registerFileRepresentation(
        forTypeIdentifier: UTType.movie.identifier, fileOptions: [], visibility: .all
      ) { finish in
        finish(movie, false, nil)
        return nil
      }
      try await s.extract(provider)
      guard let added = s.active, added.name == "Extracted audio", added.at == 0.35,
        s.p.clips == project.clips, s.p.sounds.count == project.sounds.count + 1,
        s.soloID == nil, s.busy.isEmpty
      else { throw failure("Unexpected Photos import result") }
      let saved = try JSONDecoder().decode(Project.self, from: Data(contentsOf: project.json))
      let path = project.folder.appendingPathComponent(added.file)
      guard saved.sounds.last == added,
        try await AVURLAsset(url: path).loadTracks(withMediaType: .video).isEmpty,
        (await waveform(path)).max() ?? 0 > 0
      else { throw failure("Imported waveform missing") }
      s.undo()
      guard s.p.sounds == project.sounds else { throw failure("Import undo") }
      s.redo()
      guard s.p.sounds.last == added else { throw failure("Import redo") }
      s.position = s.p.duration
      try await s.addSounds([movie])
      guard s.active?.at == 0, s.active?.id != added.id, s.p.sounds.count == saved.sounds.count + 1
      else { throw failure("Repeat import from Files") }
      let prior = s.p
      let originals = Set(try files.contentsOfDirectory(atPath: prior.folder.path))
      var rejected = false
      do { try await s.addSounds([movie, silentMovie]) } catch { rejected = true }
      guard rejected, s.busy.isEmpty, s.p == prior,
        Set(try files.contentsOfDirectory(atPath: prior.folder.path)) == originals
      else { throw failure("Silent video rollback") }
      var isolated = saved
      isolated.sounds = [added]
      for i in isolated.clips.indices { isolated.clips[i].detached = true }
      let mix = try await Edit.make(isolated, 540)
      let url = try await AudioFiles.m4a(mix.asset, mix: mix.audio)
      defer { try? files.removeItem(at: url) }
      guard (await waveform(url)).max() ?? 0 > 0 else { throw failure("Silent extracted mix") }
      s.rebuild?.cancel()
      try project.save()
    }
  }
#endif
