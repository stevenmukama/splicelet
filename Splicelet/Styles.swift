import AVFoundation
import CoreImage
import SwiftUI

struct Lettering: Codable, Equatable {
  var face = "Bold", align = 1, box = false, outline = false, shadow = true, spacing = 0.0
  var motion: TitleMotion?, motionTime: Double?
  static let faces = ["Bold", "Classic", "Rounded", "Serif", "Mono", "Italic", "Condensed"]
  func font(_ n: CGFloat) -> UIFont {
    switch face {
    case "Classic": return .systemFont(ofSize: n)
    case "Rounded":
      let f = UIFont.systemFont(ofSize: n, weight: .bold)
      return UIFont(descriptor: f.fontDescriptor.withDesign(.rounded) ?? f.fontDescriptor, size: n)
    case "Serif": return UIFont(name: "Georgia-Bold", size: n) ?? .boldSystemFont(ofSize: n)
    case "Mono": return .monospacedSystemFont(ofSize: n, weight: .medium)
    case "Italic": return .italicSystemFont(ofSize: n)
    case "Condensed":
      return UIFont(name: "AvenirNextCondensed-Heavy", size: n) ?? .boldSystemFont(ofSize: n)
    default: return .systemFont(ofSize: n, weight: .heavy)
    }
  }
}
extension CIImage {
  func filtered(_ name: String, _ amount: Double) -> CIImage {
    guard amount > 0, name != "Original" else { return self }
    func tone(_ sat: Double, _ contrast: Double, _ brightness: Double) -> CIImage {
      applyingFilter(
        "CIColorControls",
        parameters: [
          "inputSaturation": sat, "inputContrast": contrast, "inputBrightness": brightness,
        ])
    }
    func tint(_ r: Double, _ g: Double, _ b: Double) -> CIImage {
      applyingFilter(
        "CIColorMatrix",
        parameters: [
          "inputRVector": CIVector(x: r, y: 0, z: 0, w: 0),
          "inputGVector": CIVector(x: 0, y: g, z: 0, w: 0),
          "inputBVector": CIVector(x: 0, y: 0, z: b, w: 0),
        ])
    }
    let result: CIImage
    switch name {
    case "Vivid": result = tone(1.55, 1.13, 0.03)
    case "Sunset": result = tint(1.35, 0.89, 0.66)
    case "Glacier": result = tint(0.71, 1.03, 1.31)
    case "Velvet":
      result = tint(1.16, 0.76, 1.08).applyingFilter(
        "CIVignette", parameters: ["inputIntensity": 1.2])
    case "Cinema":
      result = tone(0.76, 1.18, -0.015).applyingFilter(
        "CIVignette", parameters: ["inputIntensity": 1.5])
    case "Bloom":
      result = applyingFilter(
        "CIBloom",
        parameters: [
          "inputIntensity": 0.55, "inputRadius": min(extent.width, extent.height) * 0.012,
        ]
      ).cropped(to: extent)
    case "Dusk": result = tint(0.69, 0.59, 0.94)
    case "Honey": result = tint(1.28, 1.14, 0.73)
    case "Marine": result = tint(0.68, 1.22, 1.16)
    case "Paper": result = tone(0.5, 0.8, 0.12)
    case "Sepia": result = applyingFilter("CISepiaTone", parameters: ["inputIntensity": 0.9])
    case "Silvertone": result = tone(0, 1.23, 0.045)
    default:
      guard Clip.looks.contains(name) else { return self }
      result = applyingFilter("CIPhotoEffect" + name)
    }
    return amount >= 1
      ? result
      : applyingFilter(
        "CIDissolveTransition",
        parameters: [kCIInputTargetImageKey: result, kCIInputTimeKey: amount])
  }
}
struct LookTools: View {
  let s: Session
  @State var images = [String: UIImage]()
  var body: some View {
    VStack(spacing: 4) {
      ScrollView(.horizontal, showsIndicators: false) {
        HStack {
          ForEach(Clip.looks, id: \.self) { look in
            Button {
              s.change { $0.look = look }
            } label: {
              VStack(spacing: 3) {
                ZStack {
                  panel
                  if let image = images[look] { Image(uiImage: image).resizable().scaledToFill() }
                }.frame(width: 58, height: 48).clipShape(.rect(cornerRadius: 9)).overlay(
                  RoundedRectangle(cornerRadius: 9).strokeBorder(
                    s.clip.look == look ? lime : .clear, lineWidth: 2))
                Text(look).font(.caption2.bold()).foregroundStyle(
                  s.clip.look == look ? lime : .white)
              }
            }
          }
        }
      }
      .task(id: s.clip.file + String(s.clip.start)) {
        let g = AVAssetImageGenerator(
          asset: AVURLAsset(url: s.p.folder.appendingPathComponent(s.clip.file)))
        g.maximumSize = CGSize(width: 192, height: 192)
        g.appliesPreferredTrackTransform = true
        guard let frame = try? await g.image(at: time(s.clip.start)).image else { return }
        let result = await Task.detached(priority: .utility) {
          let context = CIContext(options: [.cacheIntermediates: false])
          let base = CIImage(cgImage: frame)
          var output = [String: UIImage]()
          for name in Clip.looks {
            if let image = context.createCGImage(base.filtered(name, 1), from: base.extent) {
              output[name] = UIImage(cgImage: image)
            }
          }
          return output
        }.value
        if !Task.isCancelled { images = result }
      }
      HStack {
        Text("Strength")
        Slider(
          value: Binding(get: { s.clip.strength ?? 1 }, set: { v in s.change { $0.strength = v } }),
          in: 0...1
        ).disabled(s.clip.look == "Original")
        Button("Reset") {
          s.change {
            $0.look = "Original"
            $0.strength = 1
            $0.light = 0
            $0.contrast = 1
          }
        }
      }
      HStack {
        Text("Brightness")
        Slider(value: s.binding(\.light), in: -0.4...0.4)
      }
      HStack {
        Text("Contrast")
        Slider(value: s.binding(\.contrast), in: 0.5...1.6)
      }
    }.font(.caption)
  }
}
struct TitleTools: View {
  let s: Session
  @FocusState var focus: Bool
  var body: some View {
    let c = s.clip
    VStack(spacing: 9) {
      HStack {
        TextField("Title, caption or emoji", text: s.binding(\.title), axis: .vertical).lineLimit(
          1...4
        ).textFieldStyle(.roundedBorder).focused($focus)
        if focus {
          Button("Done") { focus = false }
        } else {
          Button {
            s.change { $0.title = "" }
          } label: {
            Image(systemName: "trash")
          }.tint(.pink)
        }
      }
      TitleMotionBar(s: s)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack {
          ForEach(Lettering.faces, id: \.self) { name in
            Button {
              s.change { $0.typeStyle.face = name }
            } label: {
              Text(name).font(Font(Lettering(face: name).font(15))).padding(.horizontal, 10).frame(
                height: 32
              ).foregroundStyle(c.typeStyle.face == name ? .black : .white).background(
                c.typeStyle.face == name ? lilac : panel, in: .capsule)
            }
          }
        }
      }
      HStack(spacing: 6) {
        ForEach(Clip.colors.indices, id: \.self) { i in
          Button {
            s.change { $0.color = i }
          } label: {
            Circle().fill(Color(uiColor: Clip.colors[i])).frame(width: 24, height: 24).overlay(
              Circle().strokeBorder(i == c.color ? lilac : .clear, lineWidth: 3))
          }.accessibilityLabel("Color \(i+1)")
        }
      }
      bar("Size", s.binding(\.font), 0.025...0.24)
      Picker("Alignment", selection: s.binding(\.typeStyle.align)) {
        ForEach(0..<3, id: \.self) { i in
          Image(systemName: ["text.alignleft", "text.aligncenter", "text.alignright"][i]).tag(i)
        }
      }.pickerStyle(.segmented)
      HStack {
        chip("Background", s.binding(\.typeStyle.box))
        chip("Outline", s.binding(\.typeStyle.outline))
        chip("Shadow", s.binding(\.typeStyle.shadow))
      }
      Text("Drag on the preview to reposition the title.").font(.caption).foregroundStyle(
        .secondary)
      bar("Spacing", s.binding(\.typeStyle.spacing), -0.06...0.3)
      bar("Vertical", s.binding(\.ty), 0.05...0.95)
      bar("Horizontal", s.binding(\.tx), 0.05...0.95)
      bar("Start", s.binding(\.appear), 0...max(0.001, c.disappear - 0.001), c.duration)
      bar("End", s.binding(\.disappear), min(0.999, c.appear + 0.001)...1, c.duration)
      Button("Reset styling") {
        s.change {
          $0.styling = nil
          $0.font = 0.09
          $0.color = 0
          $0.tx = 0.5
          $0.ty = 0.75
          $0.appear = 0
          $0.disappear = 1
        }
      }
    }
  }
  func chip(_ label: String, _ b: Binding<Bool>) -> some View {
    Button(label) { b.wrappedValue.toggle() }.font(.caption.bold()).padding(9).foregroundStyle(
      b.wrappedValue ? .black : .white
    ).background(b.wrappedValue ? lime : panel, in: .capsule)
  }
  func bar(
    _ label: String, _ b: Binding<Double>, _ range: ClosedRange<Double>, _ seconds: Double? = nil
  ) -> some View {
    HStack {
      Text(label).frame(width: 70, alignment: .leading)
      Slider(value: b, in: range).accessibilityLabel(label)
      if let seconds { Text(String(format: "%.2fs", seconds * b.wrappedValue)).monospacedDigit() }
    }.font(.caption)
  }
}
