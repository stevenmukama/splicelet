import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// The picker owns the URL only for the duration of the provider callback.
struct AudioVideoPicker: UIViewControllerRepresentable {
  let picked: (NSItemProvider?) -> Void
  func makeCoordinator() -> Coordinator { Coordinator(picked) }
  func makeUIViewController(context: Context) -> PHPickerViewController {
    var configuration = PHPickerConfiguration()
    configuration.filter = .videos
    configuration.selectionLimit = 1
    configuration.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = context.coordinator
    return picker
  }
  func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}
  final class Coordinator: NSObject, PHPickerViewControllerDelegate {
    let picked: (NSItemProvider?) -> Void
    init(_ picked: @escaping (NSItemProvider?) -> Void) { self.picked = picked }
    func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
      picked(results.first?.itemProvider)
    }
  }
}

extension AudioFiles {
  static func localMovie(_ provider: NSItemProvider) async throws -> URL {
    let type = provider.registeredContentTypes.first { $0.conforms(to: .movie) } ?? .movie
    return try await withCheckedThrowingContinuation { continuation in
      provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
        guard let url else {
          continuation.resume(
            throwing: error
              ?? failure(
                "Photos couldn’t load this video. Download it in Photos or choose it from Files."))
          return
        }
        let ext =
          url.pathExtension.isEmpty ? type.preferredFilenameExtension ?? "mov" : url.pathExtension
        let local = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
          .appendingPathExtension(ext)
        do {
          try files.copyItem(at: url, to: local)
          continuation.resume(returning: local)
        } catch { continuation.resume(throwing: error) }
      }
    }
  }

  /// Isolate the audio before encoding so the source video codec and orientation are irrelevant.
  static func soundtrack(_ asset: AVAsset) async throws -> URL {
    let tracks = try await asset.loadTracks(withMediaType: .audio)
    guard !tracks.isEmpty else {
      throw failure("This video has no audio track. Choose a video with sound.")
    }
    let composition = AVMutableComposition()
    for track in tracks {
      let range = try await track.load(.timeRange)
      guard range.duration.seconds.isFinite, range.duration.seconds > 0.04,
        let target = composition.addMutableTrack(
          withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
      else { continue }
      try target.insertTimeRange(range, of: track, at: max(.zero, range.start))
    }
    guard composition.duration.seconds > 0 else { throw failure("This video has no usable audio.") }
    return try await m4a(composition)
  }

  static func stage(_ source: URL, folder: URL, video: Bool, at: Double, limit: Double) async throws
    -> Sound
  {
    let access = source.startAccessingSecurityScopedResource()
    defer { if access { source.stopAccessingSecurityScopedResource() } }
    let asset = AVURLAsset(url: source)
    let isMovie: Bool
    if video {
      isMovie = true
    } else {
      isMovie = try await !asset.loadTracks(withMediaType: .video).isEmpty
    }
    let file = UUID().uuidString + "." + (isMovie ? "m4a" : source.pathExtension)
    let destination = folder.appendingPathComponent(file)
    do {
      if isMovie {
        let encoded = try await soundtrack(asset)
        defer { try? files.removeItem(at: encoded) }
        try files.moveItem(at: encoded, to: destination)
      } else {
        try files.copyItem(at: source, to: destination)
      }
      var sound = try await Sound.read(destination, file: file, at: at, limit: limit)
      sound.name = isMovie ? "Extracted audio" : source.deletingPathExtension().lastPathComponent
      return sound
    } catch {
      try? files.removeItem(at: destination)
      throw error
    }
  }
}

extension Session {
  var audioInsertionTime: Double { p.duration - position <= 0.1 ? 0 : max(0, position) }

  func extract(_ provider: NSItemProvider) async throws {
    pause()
    busy = "Loading video from Photos…"
    defer { busy = "" }
    let url = try await AudioFiles.localMovie(provider)
    defer { try? files.removeItem(at: url) }
    try await addSounds([url], video: true)
  }

  func addSounds(_ urls: [URL], video: Bool = false) async throws {
    guard !urls.isEmpty else { return }
    pause()
    busy = video ? "Extracting audio…" : "Importing audio…"
    defer { busy = "" }
    let before = p
    let at = audioInsertionTime
    var draft = before
    var staged = [Sound]()
    do {
      for url in urls {
        let sound = try await AudioFiles.stage(
          url, folder: before.folder, video: video, at: at, limit: before.duration)
        staged.append(sound)
        try Task.checkCancellation()
      }
      guard p == before, let last = staged.last else {
        throw failure("The project changed. Please import again.")
      }
      draft.sounds += staged
      draft.updated = Date()
      try draft.save()
      soloID = nil
      position = at
      selectedSound = last.id
      apply(draft, index, jump: false, alreadySaved: true)
      followPlayhead()
      audioNotice =
        (staged.count == 1 ? last.name : "\(staged.count) tracks") + " added at " + precise(at)
    } catch {
      for sound in staged {
        try? files.removeItem(at: before.folder.appendingPathComponent(sound.file))
      }
      throw error
    }
  }
}
