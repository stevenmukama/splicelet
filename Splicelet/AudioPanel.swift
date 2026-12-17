import SwiftUI

struct AudioPanel: View {
  let s: Session
  @Binding var tab: Int
  @Binding var mark: Double?
  @State var rename = false
  @State var name = ""
  @State var tone = Tone()
  @State var side = 0
  @State var mixTool: MixTool?
  var body: some View {
    VStack(spacing: 7) {
      HStack(spacing: 4) {
        ForEach(Array(["Trim", "Volume", "Beats", "Effects", "More"].enumerated()), id: \.offset) {
          i, title in
          Button {
            tab = i
          } label: {
            Text(title).font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.8).frame(
              maxWidth: .infinity
            ).frame(height: 31)
              .foregroundStyle(tab == i ? .black : .white).background(
                tab == i ? lime : .clear, in: Capsule())
          }
        }
      }
      if let a = s.active {
        if tab == 2 {
          BeatPanel(s: s, a: a)
        } else if let group = s.p.group(a), group.locked {
          Spacer()
          Label(group.name, systemImage: "lock.fill")
          Text("Unlock this group in Arrange.").font(.caption)
          Spacer()
        } else if a.locked == true {
          Spacer()
          Label(a.name, systemImage: "lock.fill")
          Button("Unlock track") {
            var b = a
            b.locked = false
            s.update(b)
          }
          Spacer()
        } else {
          ScrollView {
            VStack(spacing: 9) {
              switch tab {
              case 0: trim(a)
              case 1: volume(a)
              case 3: effects(a)
              default: more(a)
              }
            }.padding(.bottom, 6)
          }.id(tab)
        }
      } else {
        Spacer()
        Text("Select a waveform to edit audio.").font(.subheadline).foregroundStyle(.secondary)
        restore
        Spacer()
      }
    }.padding(9).background(panel, in: .rect(cornerRadius: 20))
      .onChange(of: s.active?.id) {
        mark = nil
        tone = Tone()
      }
      .alert("Rename audio", isPresented: $rename) {
        TextField("Name", text: $name)
        Button("Save") {
          if var a = s.active, !name.isEmpty {
            a.name = name
            s.commit(a)
          }
        }
        Button("Cancel", role: .cancel) {}
      }
      .sheet(item: $mixTool) { tool in
        if let a = s.active { MixInspector(s: s, a: a, tool: tool) }
      }
  }
  func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
    Button(action: run) {
      VStack(spacing: 5) {
        Image(systemName: symbol).font(.system(size: 17, weight: .medium))
        Text(title).lineLimit(1).minimumScaleFactor(0.7).font(.system(size: 11, weight: .medium))
      }.frame(maxWidth: .infinity, minHeight: 46).background(panel, in: .rect(cornerRadius: 10))
    }.tint(.white)
  }
  func boundary(_ a: Sound, _ left: Bool, _ target: Double) {
    let b = a.trimmed(left, to: target, limit: s.p.duration)
    if b != a { s.commit(b) }
    s.seek(left ? b.at : b.end)
    s.followPlayhead()
  }
  @ViewBuilder func trim(_ a: Sound) -> some View {
    HStack(spacing: 5) {
      action("Trim left", "arrow.right.to.line") { boundary(a, true, s.position) }.disabled(
        s.position <= a.at || s.position >= a.end - 0.04)
      action("Split", "scissors") {
        s.selectedSound = a.id
        s.splitSound()
      }.disabled(s.position - a.at <= 0.04 || a.end - s.position <= 0.04)
      action("Trim right", "arrow.left.to.line") { boundary(a, false, s.position) }.disabled(
        s.position <= a.at + 0.04 || s.position >= a.end)
      action(mark == nil ? "Mark in" : "Cut range", mark == nil ? "flag" : "scissors") {
        if let mark {
          s.cutMiddle(a, from: mark, to: s.position)
          self.mark = nil
        } else {
          mark = s.position
        }
      }
      action("Delete", "trash") { s.deleteSound(a) }
    }
    HStack(spacing: 6) {
      Button {
        side = 0
        s.pause()
        s.seek(a.at)
      } label: {
        Text("In  " + precise(a.at))
      }.foregroundStyle(side == 0 ? lime : .white)
      Spacer()
      Button {
        s.selectedSound = a.id
        s.previewBoundary(a, left: side == 0)
      } label: {
        Image(systemName: s.previewStop == nil ? "ear" : "stop.fill")
          .foregroundStyle(lime).frame(width: 30, height: 24).background(
            lime.opacity(0.1), in: Capsule())
      }.disabled(!s.ready).accessibilityLabel(side == 0 ? "Preview in point" : "Preview out point")
      if let mark {
        Button("Clear " + precise(mark)) { self.mark = nil }.foregroundStyle(.orange)
      } else {
        Text(String(format: "%.2fs", a.duration)).foregroundStyle(.secondary)
      }
      Spacer()
      Button {
        side = 1
        s.pause()
        s.seek(a.end)
      } label: {
        Text("Out  " + precise(a.end))
      }.foregroundStyle(side == 1 ? lime : .white)
    }.font(.system(size: 11, weight: .semibold, design: .monospaced)).minimumScaleFactor(0.75)
    HStack(spacing: 6) {
      ForEach([-0.1, -0.01, 0.01, 0.1], id: \.self) { d in
        Button {
          boundary(a, side == 0, (side == 0 ? a.at : a.end) + d)
        } label: {
          Text(String(format: "%+.2f", d)).font(.caption.monospacedDigit()).frame(
            maxWidth: .infinity, minHeight: 30
          ).background(panel, in: .rect(cornerRadius: 8))
        }
      }
    }
    Text("Tap In or Out, then the ear to hear that edge. Double-tap a clip for volume editing.")
      .font(.caption).foregroundStyle(.secondary)
    row("Position", a, \.at, max(0, s.p.duration - 0.04)).padding(.top, 14)
    row("Slip", a, \.start, a.length - a.duration)
    Text("Swipe the ruler to scrub. Mark in, move the playhead, then cut the range to leave a gap.")
      .font(.caption).foregroundStyle(.secondary)
  }
  func slider(
    _ label: String, _ b: Binding<Double>, _ range: ClosedRange<Double>, _ unit: String = ""
  ) -> some View {
    HStack(spacing: 6) {
      Text(label).frame(width: 70, alignment: .leading)
      Slider(value: b, in: range).accessibilityLabel(label)
      Text(String(format: "%.2f", b.wrappedValue) + unit).frame(width: 56, alignment: .trailing)
    }.font(.caption.monospacedDigit())
  }
  func row(_ title: String, _ a: Sound, _ key: WritableKeyPath<Sound, Double>, _ high: Double)
    -> some View
  {
    slider(
      title,
      Binding(
        get: { min(high, a[keyPath: key]) },
        set: { v in
          var b = s.active ?? a
          b[keyPath: key] = v
          s.commit(b, merge: true)
        }), 0...max(0.001, high)
    ).disabled(high <= 0)
  }
  @ViewBuilder func volume(_ a: Sound) -> some View {
    HStack(spacing: 5) {
      action("Curves", "point.topleft.down.to.point.bottomright.curvepath") { mixTool = .keys }
      action("Crossfade", "arrow.triangle.2.circlepath") { mixTool = .transition }
      action("Balance", "slider.horizontal.3") { mixTool = .balance }
      action("Duck", "waveform.path.ecg") { mixTool = .duck }
    }
    if a.duck != nil {
      Button("Remove ducking from this clip") {
        var b = a
        b.duck = nil
        s.commit(b)
      }.font(.caption.bold())
    }
    let x = s.position - a.at + a.start
    let exists = a.keys.contains { abs($0.x - x) < 0.006 }
    HStack {
      Button(
        exists ? "Remove keyframe" : "Add keyframe",
        systemImage: exists ? "diamond.fill" : "diamond"
      ) {
        var b = a
        if exists {
          b.keys.removeAll { abs($0.x - x) < 0.006 }
        } else {
          b.keys.append(GainPoint(x: x, level: a.level(x)))
        }
        s.commit(b)
      }.disabled(s.position < a.at || s.position > a.end)
      Spacer()
      Button(a.muted ? "Unmute" : "Mute") {
        var b = a
        b.muted.toggle()
        s.commit(b)
      }
      Button("Reset") {
        var b = a
        b.keys = []
        b.duck = nil
        b.keyCurve = nil
        b.incoming = nil
        b.outgoing = nil
        b.fadeIn = 0
        b.fadeOut = 0
        b.volume = 1
        b.muted = false
        s.commit(b)
      }
    }.font(.caption.bold())
    Text(
      "Tap the wave to add a point. Drag a point to shape the mix, the line for volume or the arrows for fades."
    )
    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    slider(
      "Key level",
      Binding(
        get: { a.level(x) },
        set: { v in
          var b = s.active ?? a
          b.keys.removeAll { abs($0.x - x) < 0.006 }
          b.keys.append(GainPoint(x: x, level: v))
          s.commit(b, merge: true)
        }), 0...1
    ).disabled(s.position < a.at || s.position > a.end)
    row("Volume", a, \.volume, 1)
    row("Fade in", a, \.fadeIn, max(0, a.duration - a.fadeOut))
    row("Fade out", a, \.fadeOut, max(0, a.duration - a.fadeIn))
    ScrollView(.horizontal) {
      HStack {
        ForEach(a.keys.filter { $0.x >= a.start && $0.x <= a.start + a.duration }, id: \.x) { k in
          Button("◆ " + precise(k.x - a.start + a.at)) {
            s.pause()
            s.seek(k.x - a.start + a.at)
          }.font(.caption)
        }
      }
    }
  }
  @ViewBuilder func effects(_ a: Sound) -> some View {
    HStack(spacing: 8) {
      ForEach([MixTool.noise, .voice]) { tool in
        Button {
          mixTool = tool
        } label: {
          Label(tool.rawValue, systemImage: tool.icon).font(.caption.bold()).lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity, minHeight: 38).foregroundStyle(lime)
            .background(lime.opacity(0.12), in: .rect(cornerRadius: 12))
        }
      }
    }
    HStack {
      Button("Voice") { tone = Tone(bass: -4, mid: 4, treble: 2, gate: true) }
      Button("Bass") { tone = Tone(bass: 6, mid: 1) }
      Button("Reset") { tone = Tone() }
      Spacer()
      Button("Apply") {
        let settings = tone
        Task {
          await s.applyEffects(a, settings)
          tone = Tone()
        }
      }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(tone == Tone())
    }.font(.caption.bold())
    slider("Speed", $tone.rate, 0.5...2, "×")
    slider("Pitch", $tone.pitch, -12...12, "st")
    slider("Bass", $tone.bass, -12...12)
    slider("Mid", $tone.mid, -12...12)
    slider("Treble", $tone.treble, -12...12)
    Toggle("Reduce quiet noise", isOn: $tone.gate)
    Toggle("Normalize peak level", isOn: $tone.normalize)
    Toggle("Reverse audio", isOn: $tone.reverse)
    Text("Apply renders a new audio clip. Undo restores the previous sound.").font(.caption)
      .foregroundStyle(.secondary)
  }
  var restore: some View {
    Menu {
      ForEach(Array(s.p.clips.enumerated()), id: \.element.id) { i, c in
        if s.audioRanges[c.file]?.isValid == true {
          Button("Restore Video \\(i+1) audio") { s.resetAudio(c.id) }
        }
      }
    } label: {
      Label("Restore", systemImage: "arrow.counterclockwise")
    }
  }
  @ViewBuilder func more(_ a: Sound) -> some View {
    HStack {
      action("Copy", "doc.on.doc") { s.clipboard = a }
      action("Paste", "doc.on.clipboard") { s.pasteSound() }.disabled(s.clipboard == nil)
      action("Rename", "pencil") {
        name = a.name
        rename = true
      }
      action("Lock", "lock") {
        var b = a
        b.locked = true
        s.commit(b)
      }
    }
    HStack {
      action("Beats", "metronome") { tab = 2 }
      action("Cut silence", "waveform") { Task { await s.analyze(a, mode: "Silence") } }
      action("Detach", "link") { s.detach(a) }.disabled(!s.isLinked(a))
    }
    HStack {
      restore
      Spacer()
      Button("Balance mix") { mixTool = .balance }
    }.font(.caption.bold())
  }
}
