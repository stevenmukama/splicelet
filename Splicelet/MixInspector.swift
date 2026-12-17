import SwiftUI

enum MixTool: String, Identifiable {
  case noise = "Noise reduction"
  case voice = "Enhance voice"
  case duck = "Auto ducking"
  case balance = "Balance mix"
  case transition = "Crossfade"
  case keys = "Volume curves"
  var id: String { rawValue }
  var icon: String {
    switch self {
    case .noise: return "wind"
    case .voice: return "mic.fill"
    case .duck: return "waveform.path.ecg"
    case .balance: return "slider.horizontal.3"
    case .transition: return "arrow.left.and.right"
    case .keys: return "diamond.fill"
    }
  }
}

enum VoiceStyle: String, CaseIterable {
  case natural = "Natural"
  case studio = "Studio"
  case warm = "Warm"
  case clear = "Clear"
  func tone(_ v: Double) -> Tone {
    var t = Tone()
    switch self {
    case .natural: t.mid = 1.5
    case .studio:
      t.bass = -3
      t.mid = 3
      t.treble = 2
    case .warm:
      t.bass = 3
      t.mid = 1.5
      t.treble = -1
    case .clear:
      t.bass = -5
      t.mid = 4
      t.treble = 3
    }
    t.bass *= v
    t.mid *= v
    t.treble *= v
    t.presence = v
    return t
  }
}

struct MixInspector: View {
  let s: Session
  let a: Sound
  let tool: MixTool
  @Environment(\.dismiss) private var dismiss
  @State private var strength = 0.65
  @State private var duck = DuckSettings()
  @State private var style = VoiceStyle.studio
  @State private var curve = GainCurve.smooth
  @State private var duration = 0.5
  @State private var preview: AudioProposal?
  @State private var work: Task<Void, Never>?
  @State private var issue = ""
  @State private var paste = false
  @State private var applied = false
  private var target: Sound? { s.transitionTarget(a) }
  private var maxFade: Double { min(5, a.duration / 2, (target?.duration ?? 0) / 2) }
  var body: some View {
    NavigationStack {
      VStack(spacing: 16) {
        ScrollView {
          VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
              Image(systemName: tool.icon).font(.title3).foregroundStyle(lime)
                .frame(width: 44, height: 44).background(lime.opacity(0.13), in: Circle())
              VStack(alignment: .leading, spacing: 4) {
                Text(tool == .balance ? "All audible tracks" : a.name).font(.headline).lineLimit(1)
                Text(tool == .balance ? "Project mix" : precise(a.at) + "  –  " + precise(a.end))
                  .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
              }
            }
            controls.disabled(work != nil)
          }.padding(18).background(.white.opacity(0.055), in: .rect(cornerRadius: 22))
        }.scrollBounceBehavior(.basedOnSize)
        if !issue.isEmpty { Text(issue).foregroundStyle(.orange).font(.callout) }
        Button(action: prepare) {
          HStack {
            if work != nil {
              ProgressView().tint(.black)
              Text("Preparing preview…")
            } else {
              Label("Preview mix", systemImage: "play.fill")
            }
          }.font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(.black)
            .background(lime, in: .rect(cornerRadius: 16))
        }.disabled(work != nil || (tool == .transition && maxFade < 0.01))
      }.padding().navigationTitle(tool.rawValue).navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Close") { dismiss() } }
    }.tint(lime).preferredColorScheme(.dark)
      .onAppear {
        s.pause()
        if tool == .keys { curve = a.keyCurve ?? .linear }
        if tool == .transition {
          duration = min(duration, maxFade)
          curve = .power
        }
      }
      .onDisappear { work?.cancel() }
      .sheet(item: $preview, onDismiss: { if applied { dismiss() } }) { proposal in
        AudioReview(s: s, proposal: proposal) { applied = true }
      }
  }

  @ViewBuilder private var controls: some View {
    switch tool {
    case .noise:
      Text(
        "Soften low rumble and steady noise between words. Start low to keep quiet syllables clear."
      )
      control("Reduction", $strength)
    case .voice:
      Picker("Voice", selection: $style) {
        ForEach(VoiceStyle.allCases, id: \.self) { Text($0.rawValue) }
      }.pickerStyle(.segmented)
      Text("Even out soft and loud phrases while shaping vocal tone.")
      control("Strength", $strength)
    case .duck:
      Text(
        "Use this clip as the foreground. Lower overlapping unlocked tracks during louder passages. This replaces earlier ducking and keeps manual keyframes."
      )
      control("Reduction", $duck.depth)
      control("Sensitivity", $duck.sensitivity)
      control("Attack", $duck.attack, 0.02...0.6, seconds: true)
      control("Release", $duck.release, 0.05...2, seconds: true)
    case .balance:
      Text(
        "Match average levels across unlocked clips, ignoring quiet pauses. Leave headroom for simultaneous sounds. Fades and volume points stay in place."
      )
    case .keys, .transition:
      if tool == .transition {
        if let target, maxFade >= 0.01 {
          Label("Into " + target.name, systemImage: "arrow.right").font(.headline)
          Text("Moves the next clip to overlap this one. Review the timing before applying.")
          control("Overlap", $duration, 0.01...max(0.011, maxFade), seconds: true)
        } else {
          Text("Select a clip with another clip starting after it.")
        }
      } else {
        Text("Choose how the volume changes between points.")
        HStack {
          Button("Copy points") {
            s.volumePattern = a
            issue = "Copied. Open Curves on another clip to paste."
          }
          .disabled(a.keys.isEmpty)
          Spacer()
          if let source = s.volumePattern {
            Button(paste ? "Use own points" : "Paste to fit") {
              paste.toggle()
              curve = (paste ? source.keyCurve : a.keyCurve) ?? .linear
              issue = ""
            }
          }
        }.font(.callout.bold())
        if paste {
          Text("The copied pattern will replace visible points and fit this clip.").font(.caption)
        }
      }
      curveGraph
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())]) {
        ForEach(GainCurve.allCases, id: \.self) { c in
          Button {
            curve = c
          } label: {
            Text(c.rawValue).font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 38)
              .foregroundStyle(curve == c ? .black : .white)
              .background(curve == c ? lime : panel, in: .rect(cornerRadius: 12))
          }
        }
      }
    }
  }
  private var curveGraph: some View {
    Canvas { ctx, size in
      for i in 1...3 {
        ctx.fill(
          Path(CGRect(x: 0, y: size.height * Double(i) / 4, width: size.width, height: 1)),
          with: .color(.white.opacity(0.1)))
      }
      for reverse in [false, true] {
        if reverse && tool != .transition { continue }
        var path = Path()
        for i in 0...100 {
          let t = Double(i) / 100
          let y = curve.shape(reverse ? 1 - t : t)
          let point = CGPoint(x: t * size.width, y: 4 + (1 - y) * (size.height - 8))
          if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        ctx.stroke(path, with: .color(reverse ? .cyan : lime), lineWidth: 2.5)
      }
    }.frame(height: 85).padding(12).background(.black.opacity(0.35), in: .rect(cornerRadius: 14))
  }
  private func control(
    _ name: String, _ value: Binding<Double>, _ range: ClosedRange<Double> = 0.01...1, seconds: Bool = false
  ) -> some View {
    VStack(spacing: 3) {
      HStack {
        Text(name)
        Spacer()
        Text(
          !seconds
            ? String(format: "%.0f%%", value.wrappedValue * 100)
            : String(format: "%.2f s", value.wrappedValue)
        )
        .foregroundStyle(lime).monospacedDigit()
      }.font(.subheadline.bold())
      Slider(value: value, in: range).accessibilityLabel(name)
    }
  }
  private func prepare() {
    let original = s.p
    issue = ""
    work = Task {
      var staged: URL?
      defer { work = nil }
      do {
        var q = original
        var start = a.at
        switch tool {
        case .transition:
          q = try s.transition(a, seconds: duration, curve: curve)
          start = max(a.at, a.end - duration - 1)
        case .duck: q = try await s.ducked(a, settings: duck)
        case .balance: q = try await s.balanced()
        case .voice, .noise, .keys:
          guard a.volumeLocked != true else { throw failure("Unlock volume first.") }
          var b = a
          if tool == .keys {
            if paste, let pattern = s.volumePattern { b = a.applyingPattern(pattern) }
            guard b.keys.count >= 2 else {
              throw failure("Add at least two volume points on the waveform.")
            }
            b.keyCurve = curve
          } else {
            guard !a.protected else { throw failure("Unlock the clip before processing.") }
            let tone = tool == .voice ? style.tone(strength) : Tone(cleanup: strength)
            b = try await AudioFiles.process(a, folder: q.folder, tone: tone)
            staged = q.folder.appendingPathComponent(b.file)
          }
          try a.validate(b, in: q)
          q.materialize(a)
          guard let i = q.sounds.firstIndex(where: { $0.id == a.id }) else {
            throw failure("Select a clip first.")
          }
          q.sounds[i] = b
          if staged != nil, var map = q.beatMap, map.track == a.id {
            map.beats = map.beats.map {
              Beat(time: $0.time - a.start * map.speed, strength: $0.strength)
            }.filter { $0.time >= 0 && $0.time <= b.duration * map.speed }
            q.beatMap = map
          }
        }
        try Task.checkCancellation()
        preview = AudioProposal(
          title: tool.rawValue, original: original, project: q, start: max(0, start - 0.3),
          staged: staged)
      } catch {
        if let staged { try? files.removeItem(at: staged) }
        issue = error.localizedDescription
      }
    }
  }
}
