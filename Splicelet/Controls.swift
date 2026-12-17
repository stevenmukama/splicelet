import SwiftUI

extension Editor {
  func slide(
    _ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String = ""
  ) -> some View {
    HStack {
      Text(name).frame(width: 72, alignment: .leading)
      Slider(value: value, in: range).accessibilityLabel(name)
      Text(String(format: "%.2f", value.wrappedValue) + unit).monospacedDigit().frame(
        width: 62, alignment: .trailing)
    }.font(.caption)
  }
  func action(_ name: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      VStack(spacing: 9) {
        Image(systemName: icon).font(.title3)
        Text(name).font(.caption2)
      }.frame(maxWidth: .infinity, minHeight: 60)
    }
  }
  @ViewBuilder var controls: some View {
    let c = s.clip
    switch tool {
    case .edit:
      VStack(spacing: 15) {
        HStack {
          Text("Clip \(s.index+1) of \(s.p.clips.count)").font(.subheadline.bold())
          Spacer()
          Text(s.p.canvas.rawValue + "  ·  " + stamp(c.duration)).font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        HStack {
          action("Split", "scissors") { s.split() }
          action("Copy", "plus.square.on.square") { s.duplicate() }
          action("Left", "arrow.left") { s.move(-1) }.disabled(s.index == 0)
          action("Right", "arrow.right") { s.move(1) }.disabled(s.index == s.p.clips.count - 1)
          action("Delete", "trash") { s.remove() }.disabled(s.p.clips.count == 1).tint(.pink)
        }.tint(.white)
      }.padding(.top, 6)
    case .trim:
      slide(
        "Start", Binding(get: { s.clip.start }, set: { v in s.changeTrim(v, true) }),
        c.minimum...max(c.minimum + 0.001, c.end - 0.1), "s")
      slide(
        "End", Binding(get: { s.clip.end }, set: { v in s.changeTrim(v, false) }),
        min(c.start + 0.1, c.length - 0.001)...c.length, "s")
      Button("Restore full clip") {
        s.change {
          $0.start = $0.minimum
          $0.end = $0.length
        }
      }.font(.caption.bold())
    case .canvas:
      Picker(
        "Format",
        selection: Binding(
          get: { s.p.canvas },
          set: { v in
            var p = s.p
            p.canvas = v
            s.apply(p, s.index, jump: false)
          })
      ) {
        ForEach(CanvasSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
      }.pickerStyle(.segmented)
      HStack {
        Picker("Scale", selection: s.binding(\.fill)) {
          Text("Fit").tag(false)
          Text("Fill").tag(true)
        }.pickerStyle(.segmented).frame(width: 110)
        Slider(value: s.binding(\.zoom), in: 1...3).accessibilityLabel("Zoom")
        Button("Reset") {
          s.change {
            $0.zoom = 1
            $0.x = 0.5
            $0.y = 0.5
          }
        }.font(.caption)
      }
      slide("Horizontal", s.binding(\.x), 0...1)
      slide("Vertical", s.binding(\.y), 0...1)
    case .text:
      TitleTools(s: s)
    case .look:
      LookTools(s: s)
    case .speed:
      slide("Speed", s.binding(\.rate), 0.25...3, "×")
      HStack {
        ForEach([0.5, 1, 1.5, 2, 3], id: \.self) { v in
          Button(String(format: "%g×", v)) { s.change { $0.rate = v } }.buttonStyle(.bordered)
        }
      }
    case .sound, .captions:
      EmptyView()
    case .fade:
      if s.index + 1 < s.p.clips.count {
        Text("Transition to clip \(s.index+2)").font(.headline)
        Picker("Transition", selection: s.binding(\.dissolve)) {
          Text("Cut").tag(false)
          Text("Dissolve").tag(true)
        }.pickerStyle(.segmented)
        Button("Preview transition") {
          s.seek(s.p.offset(s.index + 1) - 0.6)
          s.toggle()
        }.disabled(!s.ready)
      } else {
        Text("Select a clip with another clip after it.").font(.subheadline).padding(.top, 38)
      }
    }
  }
}
extension Session {
  func changeTrim(_ v: Double, _ start: Bool) {
    var q = p
    if start {
      q.clips[index].start = min(v, clip.end - 0.1)
    } else {
      q.clips[index].end = max(v, clip.start + 0.1)
    }
    apply(q, index, jump: false, merge: true)
    position = q.offset(index) + (start ? 0 : max(0, q.clips[index].duration - 0.05))
  }
}
