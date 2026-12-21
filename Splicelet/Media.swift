import AVFoundation
import PhotosUI
import SwiftUI

enum Media {
  static func still(_ image: CIImage, to url: URL) async throws {
    let r = image.extent
    let k = min(1, 1920 / max(r.width, r.height))
    let w = max(2, Int(r.width * k) / 2 * 2)
    let h = max(2, Int(r.height * k) / 2 * 2)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
      ])
    let adapter = AVAssetWriterInputPixelBufferAdaptor(
      assetWriterInput: input,
      sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
      ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? failure("Cannot create photo clip.") }
    writer.startSession(atSourceTime: .zero)
    var buffer: CVPixelBuffer?
    guard let pool = adapter.pixelBufferPool,
      CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == 0, let buffer
    else { throw failure("Photo too large.") }
    CIContext().render(
      image.transformed(by: .init(a: k, b: 0, c: 0, d: k, tx: -r.minX * k, ty: -r.minY * k)),
      to: buffer)
    for i in 0..<15 {
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing else {
          throw writer.error ?? failure("Photo conversion failed.")
        }
        try await Task.sleep(for: .milliseconds(10))
      }
      guard adapter.append(buffer, withPresentationTime: time(Double(i) / 5)) else {
        throw failure("Photo conversion failed.")
      }
    }
    writer.endSession(atSourceTime: time(3))
    input.markAsFinished()
    await writer.finishWriting()
    if let error = writer.error { throw error }
  }
  static func load(_ items: [PhotosPickerItem], into project: Project) async throws -> Project {
    var p = project
    try files.createDirectory(at: p.folder, withIntermediateDirectories: true)
    var added = [URL]()
    do {
      for item in items {
        var url = p.folder.appendingPathComponent(UUID().uuidString)
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }),
          let movie = try await item.loadTransferable(type: Movie.self)
        {
          url.appendPathExtension(movie.url.pathExtension)
          try files.moveItem(at: movie.url, to: url)
          added.append(url)
        } else if let data = try await item.loadTransferable(type: Data.self),
          let image = CIImage(data: data, options: [.applyOrientationProperty: true])
        {
          url.appendPathExtension("mov")
          added.append(url)
          try await still(image, to: url)
        } else {
          throw failure("Could not load this item from Photos.")
        }
        guard let v = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first else {
          throw failure("Unsupported video.")
        }
        let r = try await v.load(.timeRange)
        guard r.duration.seconds >= 0.2 else {
          throw failure("Choose a clip at least 0.2 seconds long.")
        }
        var clip = Clip(file: url.lastPathComponent, length: r.end.seconds, end: r.end.seconds)
        clip.start = r.start.seconds
        clip.minimum = r.start.seconds
        p.clips.append(clip)
      }
      p.updated = Date()
      try p.save()
      return p
    } catch {
      for u in added { try? files.removeItem(at: u) }
      throw error
    }
  }
  static func export(_ p: Project, _ resolution: Double) async throws -> URL {
    let edit = try await Edit.make(p, resolution)
    let url = files.temporaryDirectory.appendingPathComponent("Splicelet-\(UUID().uuidString).mp4")
    guard
      let session = AVAssetExportSession(
        asset: edit.asset, presetName: AVAssetExportPresetHighestQuality)
    else { throw failure("Export unavailable.") }
    session.videoComposition = edit.video
    session.audioMix = edit.audio
    session.outputURL = url
    session.outputFileType = .mp4
    await session.export()
    guard session.status == .completed else {
      try? files.removeItem(at: url)
      throw session.error ?? failure("Export stopped.")
    }
    return url
  }
}
struct Thumb: View {
  var project: Project, clip: Clip
  @State private var image: UIImage?
  var body: some View {
    GeometryReader { geo in
      ZStack {
        panel
        if let image {
          Image(uiImage: image).resizable().scaledToFill().frame(
            width: geo.size.width, height: geo.size.height
          ).clipped()
        }
      }
    }
    // A scaled-to-fill image can extend outside its frame even when clipped.
    .contentShape(Rectangle())
    .task(id: clip.file + String(clip.start)) {
      let g = AVAssetImageGenerator(
        asset: AVURLAsset(url: project.folder.appendingPathComponent(clip.file)))
      g.appliesPreferredTrackTransform = true
      g.maximumSize = CGSize(width: 320, height: 320)
      if let result = try? await g.image(at: time(clip.start)) {
        image = UIImage(cgImage: result.image)
      }
    }
  }
}
