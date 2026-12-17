import AVFoundation
import CoreImage
import SwiftUI

enum TitleMotion: String, Codable, CaseIterable {
  case still = "Still"
  case fade = "Fade"
  case rise = "Rise"
  case pop = "Pop"
  case slide = "Slide"
  func render(_ image: CIImage, elapsed: Double, remaining: Double, length: Double) -> CIImage {
    guard self != .still else { return image }
    let duration = max(0.001, min(length, (elapsed + remaining) / 2))
    let enter = min(1, max(0, elapsed / duration))
    let exit = min(1, max(0, remaining / duration))
    let alpha = min(1, enter * 2, exit)
    let ease = pow(1 - enter, 3)
    let rect = image.extent
    var transform = CGAffineTransform.identity
    switch self {
    case .rise: transform = .init(translationX: 0, y: -rect.height * 0.5 * ease)
    case .slide: transform = .init(translationX: -rect.width * 0.16 * ease, y: 0)
    case .pop:
      let factor = 1 - 0.3 * ease + 0.09 * sin(enter * .pi)
      transform = .init(
        a: factor, b: 0, c: 0, d: factor, tx: rect.midX * (1 - factor), ty: rect.midY * (1 - factor)
      )
    default: break
    }
    let moved = image.transformed(by: transform)
    guard alpha < 1 else { return moved }
    return moved.applyingFilter(
      "CIColorMatrix",
      parameters: [
        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: alpha)
      ])
  }
}

struct TitleMotionBar: View {
  let s: Session
  var body: some View {
    let style = s.clip.typeStyle
    let motion = style.motion ?? .still
    VStack(spacing: 8) {
      HStack(spacing: 5) {
        ForEach(TitleMotion.allCases, id: \.self) { item in
          Button {
            if item != .still, !s.clip.title.isEmpty {
              let clip = s.clip
              let from = s.p.offset(s.index) + clip.duration * clip.appear
              let span = clip.duration * (clip.disappear - clip.appear)
              s.seek(from + min(span / 2, style.motionTime ?? 0.35))
            }
            s.change { $0.typeStyle.motion = item }
          } label: {
            Text(item.rawValue).font(.caption.bold()).frame(maxWidth: .infinity, minHeight: 32)
              .foregroundStyle(motion == item ? .black : .white)
              .background(motion == item ? lime : panel, in: .capsule)
          }
        }
      }
      if motion != .still {
        HStack {
          Text("Motion")
          Slider(
            value: Binding(
              get: { style.motionTime ?? 0.35 },
              set: { s.binding(\.typeStyle.motionTime).wrappedValue = $0 }), in: 0.1...1.2)
          Text(String(format: "%.2fs", style.motionTime ?? 0.35)).monospacedDigit()
          Button {
            if s.playing {
              s.pause()
              return
            }
            let clip = s.clip
            let offset = s.p.offset(s.index)
            s.seek(offset + clip.appear * clip.duration)
            s.previewStop = offset + clip.disappear * clip.duration
            s.player.play()
            s.playing = true
          } label: {
            Image(systemName: s.playing ? "stop.fill" : "play.fill").frame(width: 34, height: 32)
              .background(panel, in: Circle())
          }
          .accessibilityLabel("Preview title").disabled(!s.ready || s.clip.title.isEmpty)
        }.font(.caption)
      }
    }
  }
}

enum CaptionMode: String, Codable, CaseIterable {
  case line = "Line"
  case karaoke = "Karaoke"
  case reveal = "Reveal"
  case solo = "One word"
}
enum WordColor: String, Codable, CaseIterable {
  case lime = "Lime"
  case gold = "Gold"
  case aqua = "Aqua"
  case pink = "Pink"
  case lilac = "Lilac"
  case white = "White"
  var ink: UIColor {
    switch self {
    case .lime: return UIColor(red: 0.78, green: 1, blue: 0.4, alpha: 1)
    case .gold: return UIColor(red: 1, green: 0.82, blue: 0.26, alpha: 1)
    case .aqua: return UIColor(red: 0.25, green: 0.95, blue: 1, alpha: 1)
    case .pink: return UIColor(red: 1, green: 0.46, blue: 0.72, alpha: 1)
    case .lilac: return UIColor(red: 0.78, green: 0.68, blue: 1, alpha: 1)
    case .white: return .white
    }
  }
}

extension CaptionEditor {
  func styles(_ cc: Captions) -> some View {
    let mode = cc.mode ?? .line
    return VStack(spacing: 12) {
      HStack(spacing: 4) {
        ForEach(CaptionMode.allCases, id: \.self) { choice in
          Button {
            var p = s.p
            p.captions?.mode = choice
            s.apply(p, s.index, jump: false)
          } label: {
            Text(choice.rawValue).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.75)
              .frame(maxWidth: .infinity, minHeight: 34)
              .foregroundStyle(choice == mode ? .black : .white)
              .background(choice == mode ? lime : panel, in: .capsule)
          }
        }
      }
      HStack {
        Text("Font")
        Spacer()
        Picker(
          "Font",
          selection: Binding(
            get: { cc.face ?? "Bold" }, set: { setting(\.face, nil).wrappedValue = $0 })
        ) {
          ForEach(Lettering.faces, id: \.self) { Text($0) }
        }.labelsHidden()
      }
      if mode == .line { Toggle("Highlight current word", isOn: setting(\.highlight, true)) }
      if mode != .line || cc.highlight {
        HStack {
          ForEach(WordColor.allCases, id: \.self) { color in
            Button {
              setting(\.accent, nil).wrappedValue = color
            } label: {
              Circle().fill(Color(uiColor: color.ink)).frame(width: 24, height: 24).padding(4)
                .overlay(
                  Circle().stroke(
                    .white.opacity((cc.accent ?? .lime) == color ? 1 : 0), lineWidth: 1.5))
            }.accessibilityLabel(color.rawValue)
          }
        }
      }
      Toggle(
        "Dark background",
        isOn: Binding(get: { cc.box ?? true }, set: { setting(\.box, nil).wrappedValue = $0 }))
      HStack {
        Text("Size")
        Slider(value: setting(\.scale, 1), in: 0.65...1.45)
      }
      HStack {
        Text("Position")
        Slider(value: setting(\.placement, 0.82), in: 0.1...0.9)
      }
    }.padding(.top, 10)
  }
}
