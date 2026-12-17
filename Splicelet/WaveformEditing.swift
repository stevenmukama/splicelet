import AVFoundation
import SwiftUI

enum AudioRole: String, CaseIterable {
  case original = "Original"
  case music = "Music"
  case voice = "Voiceover"
  case effect = "Effect"
  var tint: Color {
    switch self {
    case .original: return lilac
    case .music: return lime
    case .voice: return Color(red: 0.35, green: 0.79, blue: 1)
    case .effect: return Color(red: 1, green: 0.64, blue: 0.26)
    }
  }
  var icon: String {
    switch self {
    case .original: return "film"
    case .music: return "music.note"
    case .voice: return "mic.fill"
    case .effect: return "waveform"
    }
  }
}

extension Sound {
  var defaultRole: AudioRole {
    if sourceID != nil { return .original }
    if name.hasPrefix("Voiceover") || name.localizedCaseInsensitiveContains("vocal") {
      return .voice
    }
    if name.lowercased().hasPrefix("sfx") { return .effect }
    return .music
  }

  func settingFade(incoming: Bool, seconds: Double) -> Sound {
    var b = self
    if incoming {
      b.fadeIn = max(0, min(duration - fadeOut, seconds))
    } else {
      b.fadeOut = max(0, min(duration - fadeIn, seconds))
    }
    return b
  }

  // Automation is stored in source coordinates, including points outside a trim.
  func editingPoint(_ index: Int?, local: Double, level: Double) -> Sound {
    var b = self
    var list = keys
    var x = start + min(duration, max(0, local))
    if let index {
      guard list.indices.contains(index) else { return self }
      let lo = index == 0 ? start : max(start, list[index - 1].x + 0.007)
      let hi =
        index + 1 == list.count
        ? start + duration : min(start + duration, list[index + 1].x - 0.007)
      x = lo <= hi ? min(hi, max(lo, x)) : list[index].x
      list.remove(at: index)
    } else if list.contains(where: { abs($0.x - x) < 0.007 }) {
      return self
    }
    list.append(GainPoint(x: x, level: max(0, min(1, level))))
    b.keys = list
    return b
  }
}

// Project media is immutable. Share a single decode across splits and repeated views.
actor WaveBank {
  static let shared = WaveBank()
  private var cache = [URL: [Float]]()
  private var pending = [URL: Task<[Float], Never>]()
  func values(_ url: URL) async -> [Float] {
    if let hit = cache[url] { return hit }
    if let work = pending[url] { return await work.value }
    let work = Task.detached(priority: .userInitiated) { await waveform(url) }
    pending[url] = work
    let result = await work.value
    pending[url] = nil
    if cache.count >= 48, let old = cache.keys.first { cache[old] = nil }
    if !result.isEmpty { cache[url] = result }
    return result
  }
}

struct WavePlot: View {
  let sound: Sound
  let samples: [Float]
  let tint: Color
  let start: Double
  let unit: Double
  let editing: Bool
  let showEnergy: Bool
  var body: some View {
    Canvas { ctx, size in
      let h = size.height
      var curve = Path()
      var bars = Path()
      var hot = Path()
      var accents = Path()
      var quiet = Path()
      for dx in stride(from: 0.0, through: size.width, by: 2.5) {
        let t = start + dx / unit
        let gain = sound.gain(t, sound.duration)
        let point = CGPoint(x: dx, y: (h - 8) * (1 - gain) + 4)
        if dx == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
        guard !samples.isEmpty, sound.length > 0 else { continue }
        let factor = Double(samples.count) / sound.length
        let lo = min(samples.count - 1, max(0, Int((sound.start + t) * factor)))
        let hi = max(lo + 1, min(samples.count, Int((sound.start + t + 2.5 / unit) * factor)))
        let peak = Double(samples[lo..<hi].max() ?? 0) * gain
        let height = max(1.6, (h - 3) * sqrt(min(1, peak)))
        let rect = CGRect(x: dx, y: (h - height) / 2, width: 1.7, height: height)
        if peak >= 0.98 {
          hot.addRect(rect)
        } else if showEnergy && peak > 0.38 {
          accents.addRect(rect)
        } else if peak < 0.003 {
          quiet.addRect(rect)
        } else {
          bars.addRoundedRect(in: rect, cornerSize: CGSize(width: 0.8, height: 0.8))
        }
      }
      ctx.fill(bars, with: .color(tint.opacity(editing ? 0.52 : 0.91)))
      ctx.fill(accents, with: .color(beatGold))
      ctx.fill(hot, with: .color(.red))
      ctx.fill(quiet, with: .color(tint.opacity(0.32)))
      if editing || !sound.keys.isEmpty || sound.fadeIn + sound.fadeOut > 0 {
        ctx.stroke(
          curve, with: .color(.white.opacity(editing ? 1 : 0.76)), lineWidth: editing ? 2 : 1.1)
        for key in sound.keys {
          let local = key.x - sound.start
          guard local >= 0, local <= sound.duration else { continue }
          let x = (local - start) * unit
          let y = (h - 8) * (1 - sound.gain(local, sound.duration)) + 4
          let r = editing ? 5.0 : 3.0
          let dot = Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
          ctx.fill(dot, with: .color(.white))
          ctx.stroke(dot, with: .color(ink), lineWidth: 1)
        }
      }
    }.allowsHitTesting(false)
  }
}

// A directional pan recognizer leaves ordinary vertical scrolling to the track list.
struct WavePan: UIViewRepresentable {
  var verticalOnly = false
  var changed: (CGPoint, CGSize) -> Void
  var finish: (Bool) -> Void
  var tapped: ((CGPoint) -> Void)?
  func makeCoordinator() -> Handler { Handler(self) }
  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    let pan = UIPanGestureRecognizer(
      target: context.coordinator, action: #selector(Handler.pan(_:)))
    pan.maximumNumberOfTouches = 1
    pan.delegate = context.coordinator
    view.addGestureRecognizer(pan)
    if tapped != nil {
      let tap = UITapGestureRecognizer(
        target: context.coordinator, action: #selector(Handler.tap(_:)))
      tap.require(toFail: pan)
      view.addGestureRecognizer(tap)
    }
    return view
  }
  func updateUIView(_ view: UIView, context: Context) { context.coordinator.owner = self }
  final class Handler: NSObject, UIGestureRecognizerDelegate {
    var owner: WavePan
    init(_ owner: WavePan) { self.owner = owner }
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      guard owner.verticalOnly, let pan = gestureRecognizer as? UIPanGestureRecognizer else {
        return true
      }
      let v = pan.velocity(in: pan.view)
      return abs(v.y) > abs(v.x)
    }
    // Give the dragged control priority over the parent vertical scroll view.
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldBeRequiredToFailBy other: UIGestureRecognizer
    ) -> Bool {
      guard let list = other.view as? UIScrollView, let surface = gestureRecognizer.view else {
        return false
      }
      return other === list.panGestureRecognizer && surface.isDescendant(of: list)
    }
    @objc func tap(_ g: UITapGestureRecognizer) { owner.tapped?(g.location(in: g.view)) }
    @objc func pan(_ g: UIPanGestureRecognizer) {
      let d = g.translation(in: g.view)
      let p = g.location(in: g.view)
      switch g.state {
      case .began, .changed:
        owner.changed(CGPoint(x: p.x - d.x, y: p.y - d.y), CGSize(width: d.x, height: d.y))
      case .ended: owner.finish(true)
      case .cancelled, .failed: owner.finish(false)
      default: break
      }
    }
  }
}

struct EnvelopeSurface: View {
  let s: Session
  let a: Sound
  let start: Double, unit: Double
  @Binding var draft: Sound?
  @Binding var readout: String
  enum Target: Equatable {
    case volume, fadeIn, fadeOut
    case key(Int)
  }
  @State private var target: Target?
  var body: some View {
    GeometryReader { g in
      let b = draft ?? a
      let h = g.size.height
      let l = (b.fadeIn - start) * unit
      let r = (b.duration - b.fadeOut - start) * unit
      ZStack(alignment: .topLeading) {
        ForEach([true, false], id: \.self) { incoming in
          let x = incoming ? l : r
          if x >= -0.5 && x <= g.size.width + 0.5 {
            Image(systemName: incoming ? "arrow.up.right" : "arrow.down.right")
              .font(.system(size: 10, weight: .bold)).foregroundStyle(ink)
              .frame(width: 18, height: 18).background(.white, in: Circle())
              .offset(x: max(0, min(g.size.width - 18, x - 9)))
          }
        }
        WavePan(
          changed: { p, delta in
            let local = start + p.x / unit
            let chosen: Target
            if let target {
              chosen = target
            } else {
              s.pause()
              if p.y <= 19 && min(abs(p.x - l), abs(p.x - r)) <= 17 {
                chosen = abs(p.x - l) < abs(p.x - r) ? .fadeIn : .fadeOut
              } else if let i = a.keys.indices.filter({ i in
                let t = a.keys[i].x - a.start
                return t >= 0 && t <= a.duration && abs(t - local) * unit < 16
              }).min(by: {
                abs(a.keys[$0].x - a.start - local) < abs(a.keys[$1].x - a.start - local)
              }) {
                chosen = .key(i)
              } else {
                chosen = .volume
              }
              target = chosen
            }
            let seconds = delta.width / unit
            switch chosen {
            case .volume:
              var next = a
              next.volume = max(0, min(1, a.volume - delta.height / max(40, h - 8)))
              draft = next
              readout = "Volume  \(Int((next.volume*100).rounded()))%"
            case .fadeIn, .fadeOut:
              let incoming = chosen == .fadeIn
              let next = a.settingFade(
                incoming: incoming, seconds: incoming ? a.fadeIn + seconds : a.fadeOut - seconds)
              draft = next
              readout =
                (incoming ? "Fade in  " : "Fade out  ")
                + precise(incoming ? next.fadeIn : next.fadeOut)
            case .key(let i):
              guard a.keys.indices.contains(i) else { return }
              let key = a.keys[i]
              let next = a.editingPoint(
                i, local: key.x - a.start + seconds,
                level: key.level - delta.height / max(40, h - 8))
              draft = next
              readout =
                precise(next.at + next.keys[i].x - next.start)
                + "  •  \(Int(next.keys[i].level*100))%"
            }
          },
          finish: { commit in
            if commit, let draft, draft != a { s.commit(draft) }
            draft = nil
            target = nil
            readout = ""
          },
          tapped: { p in
            let t = min(a.duration, max(0, start + p.x / unit))
            s.pause()
            let next = a.editingPoint(nil, local: t, level: a.level(a.start + t))
            if next != a {
              s.commit(next)
              UISelectionFeedbackGenerator().selectionChanged()
            }
            s.seek(a.at + t)
            s.followPlayhead()
          })
      }
    }
  }
}

struct TwoFingerScroll: UIViewRepresentable {
  let shift: (Double) -> Void
  func makeUIView(context: Context) -> Pad { Pad() }
  func updateUIView(_ view: Pad, context: Context) { view.shift = shift }
  final class Pad: UIView, UIGestureRecognizerDelegate {
    var shift: ((Double) -> Void)?
    private lazy var pan = UIPanGestureRecognizer(target: self, action: #selector(handleScroll(_:)))
    override func didMoveToWindow() {
      super.didMoveToWindow()
      pan.view?.removeGestureRecognizer(pan)
      pan.minimumNumberOfTouches = 2
      pan.maximumNumberOfTouches = 2
      pan.delegate = self
      pan.cancelsTouchesInView = false
      window?.addGestureRecognizer(pan)
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      let v = pan.velocity(in: self)
      return bounds.contains(pan.location(in: self)) && abs(v.x) > abs(v.y)
    }
    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool { true }
    @objc func handleScroll(_ g: UIPanGestureRecognizer) {
      if g.state == .changed { shift?(g.translation(in: self).x) }
      g.setTranslation(.zero, in: self)
    }
  }
}
