import AVFoundation
import CoreImage
import UIKit

struct Segment {
  let clip: Clip, track: Int32, transform: CGAffineTransform, start: Double, fade: Double
  var incoming: BeatTransition = .dissolve
  let text: CIImage?
  init(_ c: Clip, _ id: Int32, _ t: CGAffineTransform, _ s: Double, _ f: Double, _ size: CGSize) {
    clip = c
    track = id
    transform = t
    start = s
    fade = f
    guard !c.title.isEmpty else {
      text = nil
      return
    }
    let fmt = UIGraphicsImageRendererFormat()
    fmt.scale = 1
    let style = NSMutableParagraphStyle()
    style.alignment = [NSTextAlignment.left, .center, .right][c.typeStyle.align]
    let n = min(size.width, size.height) * c.font
    let shadow = NSShadow()
    shadow.shadowColor = UIColor.black.withAlphaComponent(c.typeStyle.shadow ? 0.85 : 0)
    shadow.shadowBlurRadius = n * 0.08
    let a: NSAttributedString = .init(
      string: c.title,
      attributes: [
        .font: c.typeStyle.font(n), .kern: n * c.typeStyle.spacing,
        .strokeWidth: c.typeStyle.outline ? -3.0 : 0.0,
        .strokeColor: c.color == 4 ? UIColor.white : UIColor.black,
        .foregroundColor: Clip.colors[c.color], .paragraphStyle: style, .shadow: shadow,
      ])
    let w = size.width * 0.92
    let h = min(
      size.height,
      ceil(
        a.boundingRect(
          with: .init(width: w, height: size.height),
          options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        ).height) + 20)
    let img = UIGraphicsImageRenderer(size: .init(width: size.width, height: h), format: fmt).image
    { _ in
      if c.typeStyle.box {
        (c.color == 4 ? UIColor.white : UIColor.black).withAlphaComponent(0.69).setFill()
        UIBezierPath(
          roundedRect: CGRect(x: size.width * 0.02, y: 0, width: size.width * 0.96, height: h),
          cornerRadius: n * 0.16
        ).fill()
      }
      a.draw(
        with: CGRect(x: size.width * 0.04, y: 10, width: w, height: h - 10),
        options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
    }
    text = CIImage(image: img)?.transformed(
      by: .init(translationX: (c.tx - 0.5) * size.width, y: (1 - c.ty) * size.height - h / 2))
  }
  func frame(_ buffer: CVPixelBuffer, _ bounds: CGRect, _ now: Double) -> CIImage {
    let c = clip
    let t = transform
    var img = CIImage(cvPixelBuffer: buffer).transformed(
      by: .init(a: t.a, b: -t.b, c: -t.c, d: t.d, tx: 0, ty: 0))
    let r = img.extent
    let sx = bounds.width / r.width
    let sy = bounds.height / r.height
    let k = (c.fill ? max(sx, sy) : min(sx, sy)) * c.zoom
    img = img.transformed(
      by: .init(
        a: k, b: 0, c: 0, d: k, tx: (bounds.width - r.width * k) * c.x - r.minX * k,
        ty: (bounds.height - r.height * k) * (1 - c.y) - r.minY * k))
    img = img.filtered(c.look, c.strength ?? 1)
    if c.light != 0 || c.contrast != 1 {
      img = img.applyingFilter(
        "CIColorControls",
        parameters: [kCIInputBrightnessKey: c.light, kCIInputContrastKey: c.contrast])
    }
    img = img.composited(over: CIImage(color: .black)).cropped(to: bounds)
    let fraction = (now - start) / c.duration
    if let text, fraction >= c.appear && fraction <= c.disappear {
      let title = (c.typeStyle.motion ?? .still).render(
        text,
        elapsed: (fraction - c.appear) * c.duration,
        remaining: (c.disappear - fraction) * c.duration,
        length: c.typeStyle.motionTime ?? 0.35)
      img = title.composited(over: img)
    }
    return img.cropped(to: bounds)
  }
}
final class Plan: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
  let subtitles: CaptionOverlay?
  let timeRange: CMTimeRange, segments: [Segment]
  let enablePostProcessing = false, containsTweening = true
  let passthroughTrackID: CMPersistentTrackID = 0
  var requiredSourceTrackIDs: [NSValue]? {
    Array(Set(segments.map { $0.track })).map { NSNumber(value: $0) }
  }
  init(_ parts: [Segment], _ duration: CMTime, _ captions: Captions?) {
    subtitles = captions.map(CaptionOverlay.init)
    segments = parts
    timeRange = CMTimeRange(start: .zero, duration: duration)
  }
}
final class Renderer: NSObject, AVVideoCompositing, @unchecked Sendable {
  let context = CIContext(options: [.cacheIntermediates: false])
  let queue = DispatchQueue(label: "video.render", qos: .userInitiated)
  var sourcePixelBufferAttributes: [String: any Sendable]? {
    [
      kCVPixelBufferPixelFormatTypeKey as String: [
        kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_32BGRA,
      ]
    ]
  }
  var requiredPixelBufferAttributesForRenderContext: [String: any Sendable] {
    [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
  }
  func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}
  func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
    queue.async {
      autoreleasepool {
        guard let plan = request.videoCompositionInstruction as? Plan,
          let out = request.renderContext.newPixelBuffer()
        else {
          request.finish(with: failure("Frame unavailable."))
          return
        }
        let now = request.compositionTime.seconds
        let bounds = CGRect(origin: .zero, size: request.renderContext.size)
        var result: CIImage?
        for s in plan.segments
        where now >= s.start - 0.0001 && now < s.start + time(s.clip.duration).seconds - 0.00001 {
          guard let src = request.sourceFrame(byTrackID: s.track) else { continue }
          let img = s.frame(src, bounds, now)
          if let old = result, s.fade > 0 {
            let progress = min(1, max(0, (now - s.start) / s.fade))
            func blend(_ a: CIImage, _ b: CIImage, _ amount: Double) -> CIImage {
              a.applyingFilter(
                "CIDissolveTransition",
                parameters: [kCIInputTargetImageKey: b, kCIInputTimeKey: amount])
            }
            switch s.incoming {
            case .fade, .flash:
              let color = CIImage(color: s.incoming == .flash ? .white : .black).cropped(to: bounds)
              let amount = s.incoming == .flash ? 0.65 : 1
              result = blend(blend(old, img, progress), color, amount * (1 - abs(progress * 2 - 1)))
            case .zoom:
              let k = 1 + 0.16 * sin(Double.pi * progress)
              result = blend(old, img, progress).transformed(
                by: CGAffineTransform(
                  a: k, b: 0, c: 0, d: k, tx: bounds.midX * (1 - k), ty: bounds.midY * (1 - k))
              ).cropped(to: bounds)
            default: result = blend(old, img, progress)
            }
          } else {
            result = img
          }
        }
        guard let result else {
          request.finish(with: failure("Could not decode a video frame."))
          return
        }
        self.context.render(
          plan.subtitles?.draw(result, at: now, size: bounds.size) ?? result, to: out,
          bounds: bounds, colorSpace: CGColorSpaceCreateDeviceRGB())
        request.finish(withComposedVideoFrame: out)
      }
    }
  }
}
struct Edit {
  let asset: AVMutableComposition, video: AVMutableVideoComposition, audio: AVMutableAudioMix
  func item() -> AVPlayerItem {
    let p = AVPlayerItem(asset: asset)
    p.videoComposition = video
    p.audioMix = audio
    return p
  }
  static func make(_ project: Project, _ resolution: Double) async throws -> Edit {
    let asset = AVMutableComposition()
    let video = AVMutableVideoComposition()
    let audio = AVMutableAudioMix()
    let size = project.canvas.size(resolution)
    var parts = [Segment]()
    var mix = [AVAudioMixInputParameters]()
    func track(_ kind: AVMediaType) throws -> AVMutableCompositionTrack {
      guard
        let t = asset.addMutableTrack(
          withMediaType: kind, preferredTrackID: kCMPersistentTrackID_Invalid)
      else { throw failure("Cannot allocate media track.") }
      return t
    }
    let tracks = try [track(.video), track(.video)]
    var cursor = CMTime.zero
    for (i, c) in project.clips.enumerated() {
      try Task.checkCancellation()
      let source = AVURLAsset(url: project.folder.appendingPathComponent(c.file))
      guard let v = try await source.loadTracks(withMediaType: .video).first else {
        throw failure("Video is missing.")
      }
      let dest = tracks[i % 2]
      let fade = time(project.overlap(i))
      let at = cursor - fade
      let range = CMTimeRange(start: time(c.start), end: time(c.end))
      let duration = time(c.duration)
      try dest.insertTimeRange(range, of: v, at: at)
      dest.scaleTimeRange(.init(start: at, duration: range.duration), toDuration: duration)
      parts.append(
        Segment(
          c, dest.trackID, try await v.load(.preferredTransform), at.seconds, fade.seconds, size))
      if i > 0 { parts[i].incoming = project.clips[i - 1].transition }
      if c.detached != true, let a = try await source.loadTracks(withMediaType: .audio).first,
        let original = project.original(i, range: try await a.load(.timeRange)),
        let layer = try await original.insert(project, into: asset, until: at + duration)
      {
        mix.append(layer)
      }
      cursor = at + duration
    }
    if project.clips.count == 1 { asset.removeTrack(tracks[1]) }
    if let music = project.music {
      let src = AVURLAsset(url: project.folder.appendingPathComponent(music))
      guard let a = try await src.loadTracks(withMediaType: .audio).first else {
        throw failure("Music unavailable.")
      }
      let d = try track(.audio)
      let r = try await a.load(.timeRange)
      try d.insertTimeRange(
        .init(start: r.start, duration: min(cursor, r.duration)), of: a, at: .zero)
      let p = AVMutableAudioMixInputParameters(track: d)
      p.setVolume(Float(project.musicVolume), at: .zero)
      mix.append(p)
    }
    for sound in project.sounds {
      try Task.checkCancellation()
      var audible = sound
      if let group = sound.groupID,
        let settings = project.audioGroups?.first(where: { $0.id == group })
      {
        if settings.muted { audible.muted = true }
      }
      if let layer = try await audible.insert(project, into: asset, until: cursor) {
        mix.append(layer)
      }
    }
    audio.inputParameters = mix
    video.customVideoCompositorClass = Renderer.self
    video.renderSize = size
    video.frameDuration = CMTime(value: 1, timescale: 30)
    video.instructions = [Plan(parts, cursor, project.captions)]
    return Edit(asset: asset, video: video, audio: audio)
  }
}
