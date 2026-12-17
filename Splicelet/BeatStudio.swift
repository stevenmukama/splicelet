import AVKit
import SwiftUI

struct BeatGuides: View {
  var beats: [Beat]
  let origin: Double, unit: Double, position: Double, playing: Bool, guide: Double?
  @Environment(\.accessibilityReduceMotion) var reduce
  var body: some View {
    Canvas { ctx, size in
      var last = -10.0
      for beat in beats {
        let x = (beat.time - origin) * unit
        guard x >= 0, x <= size.width else { continue }
        let snap = abs((guide ?? -10) - beat.time) < 0.003
        let pulse = playing && !reduce && position >= beat.time && position - beat.time < 0.12
        if x - last < 3 && !snap && !pulse { continue }
        last = x
        let h = beat.strong ? 10.0 : 5.0
        let color = beatGold.opacity(beat.strong ? 1 : 0.68)
        ctx.fill(
          Path(CGRect(x: x - 0.65, y: 26 - h, width: 1.3, height: size.height)),
          with: .color(color.opacity(snap ? 1 : pulse ? 0.65 : 0.17)))
        ctx.fill(Path(CGRect(x: x - 1, y: 26 - h, width: 2, height: h)), with: .color(color))
        if beat.strong {
          var p = Path()
          p.move(to: CGPoint(x: x - 3, y: 16))
          p.addLine(to: CGPoint(x: x + 3, y: 16))
          p.addLine(to: CGPoint(x: x, y: 21))
          p.closeSubpath()
          ctx.fill(p, with: .color(color))
        }
        if pulse || snap {
          ctx.fill(
            Path(ellipseIn: CGRect(x: x - 5, y: 14, width: 10, height: 10)), with: .color(beatGold))
        }
      }
    }
  }
}

struct BeatPanel: View {
  let s: Session
  let a: Sound
  @State private var sensitivity = 0.62
  @State private var settings = false
  @State private var sync = false
  @State private var pending: String?
  var owns: Bool { s.p.beatMap?.track == a.id }
  var count: Int { owns ? s.beats.count : 0 }
  var body: some View {
    VStack(spacing: 7) {
      HStack(spacing: 7) {
        Image(systemName: "metronome.fill").foregroundStyle(beatGold)
        Text(owns ? "\(count) beats" : a.name).lineLimit(1)
        if owns, let bpm = s.tempo {
          Text("\(Int(bpm.rounded())) BPM").foregroundStyle(beatGold).monospacedDigit()
        }
        Spacer(minLength: 0)
        Button {
          s.snapBeats.toggle()
          s.beatGuide = nil
        } label: {
          Label("Snap", systemImage: "scope").foregroundStyle(s.snapBeats ? beatGold : .gray)
        }.accessibilityLabel("Snap to beats")
        Button {
          s.pause()
          settings = true
        } label: {
          Image(systemName: "slider.horizontal.3").frame(width: 32, height: 28).background(
            panel, in: Capsule())
        }.accessibilityLabel("Edit beats and tempo")
      }.font(.caption.bold())
      HStack(spacing: 6) {
        Button {
          request("Detect")
        } label: {
          Label("Detect", systemImage: "waveform.badge.magnifyingglass").frame(
            maxWidth: .infinity, minHeight: 37
          )
          .background(beatGold.opacity(0.15), in: .rect(cornerRadius: 11)).foregroundStyle(beatGold)
        }
        Button {
          request("Mark")
        } label: {
          Label("Mark", systemImage: "hand.tap.fill").frame(maxWidth: .infinity, minHeight: 37)
            .background(panel, in: .rect(cornerRadius: 11))
        }.disabled(s.position < a.at || s.position > a.end)
        Button {
          s.pause()
          sync = true
        } label: {
          Label("Sync", systemImage: "wand.and.stars").frame(maxWidth: .infinity, minHeight: 37)
            .background(count > 0 ? beatGold : panel, in: .rect(cornerRadius: 11)).foregroundStyle(
              count > 0 ? ink : .gray)
        }.disabled(count == 0)
      }.font(.subheadline.bold())
      HStack(spacing: 8) {
        Text("Sensitivity")
        Slider(value: $sensitivity, in: 0...1).tint(beatGold)
        Text("\(Int((sensitivity*100).rounded()))%").monospacedDigit().frame(width: 36)
      }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
    }.tint(.white)
      .sheet(isPresented: $settings) { BeatSettings(s: s, a: a) }
      .sheet(isPresented: $sync) { SyncStudio(s: s, original: s.p, music: a, beats: s.beats) }
      .confirmationDialog(
        "Replace the current beat markers?",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        presenting: pending
      ) { action in
        Button("Replace markers") { perform(action) }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("Your audio and cuts will stay unchanged. You can undo this.")
      }
  }
  func request(_ action: String) {
    s.selectedSound = a.id
    if s.p.beatMap != nil && (!owns || action == "Detect") {
      s.pause()
      pending = action
    } else {
      perform(action)
    }
  }
  func perform(_ action: String) {
    if action == "Detect" {
      Task { await s.detectBeats(a, sensitivity: sensitivity) }
    } else {
      let clock = s.player.currentTime().seconds
      s.editBeat(a, index: nil, to: s.playing && clock.isFinite ? clock : s.position)
    }
  }
}

struct BeatSettings: View {
  let s: Session
  let a: Sound
  @Environment(\.dismiss) var dismiss
  @State private var bpm = 120
  @State private var anchor = 0.0
  @State private var replace = false
  @State private var clear = false
  var points: [Beat] { s.p.beatMap?.track == a.id ? s.beats : [] }
  var body: some View {
    NavigationStack {
      List {
        Section {
          Stepper("\(bpm) BPM", value: $bpm, in: 30...300).font(.headline.monospacedDigit())
          Slider(
            value: Binding(get: { Double(bpm) }, set: { bpm = Int($0) }), in: 30...300, step: 1)
          Button("Build grid from " + precise(anchor)) { replace = true }
        } header: {
          Text("Tempo correction")
        } footer: {
          Text(
            "A regular grid replaces existing markers. Tap a beat below to set the timing reference."
          )
        }
        Section {
          if points.isEmpty {
            Text("Play the track and tap Mark to set beats.").foregroundStyle(.secondary)
          }
          let list = points
          ForEach(list.indices, id: \.self) { i in
            let point = list[i]
            HStack {
              Button {
                anchor = point.time
                s.seek(point.time)
                s.followPlayhead()
              } label: {
                Label(precise(point.time), systemImage: point.strong ? "diamond.fill" : "diamond")
                  .monospacedDigit()
              }
              Spacer()
              ForEach([-0.01, 0.01], id: \.self) { step in
                Button(step < 0 ? "−10" : "+10") {
                  s.editBeat(a, index: i, to: point.time + step, strong: point.strong)
                }.font(.caption.bold()).frame(width: 40, height: 34).background(
                  panel, in: Capsule())
              }
              Button(role: .destructive) {
                s.editBeat(a, index: i, to: nil)
              } label: {
                Image(systemName: "trash").frame(width: 32, height: 34)
              }
            }.buttonStyle(.borderless)
          }
          if !list.isEmpty { Button("Clear all markers", role: .destructive) { clear = true } }
        } header: {
          Text("Markers  ·  adjust in milliseconds")
        }
      }.navigationTitle("Beat Studio").toolbar { Button("Done") { dismiss() } }
        .onAppear {
          if s.p.beatMap?.track == a.id { bpm = min(300, max(30, Int((s.tempo ?? 120).rounded()))) }
          anchor = points.first?.time ?? a.at
        }
        .confirmationDialog("Replace all markers with a \(bpm) BPM grid?", isPresented: $replace) {
          Button("Build grid") {
            s.storeBeats(BeatEngine.grid(a, bpm: Double(bpm), anchor: anchor))
          }
        }
        .confirmationDialog("Clear beat markers?", isPresented: $clear) {
          Button("Clear markers", role: .destructive) {
            s.storeBeats(nil)
            dismiss()
          }
        }
    }.tint(beatGold).preferredColorScheme(.dark)
  }
}

struct SyncStudio: View {
  let s: Session
  let original: Project
  let music: Sound
  let beats: [Beat]
  var pair: Int? = nil
  @Environment(\.dismiss) var dismiss
  @State private var first = 0
  @State private var last = 0
  @State private var mode = 2
  @State private var interval = 3
  @State private var style = BeatTransition.cut
  @State private var proposal: Project?
  @State private var player = AVPlayer()
  @State private var message = ""
  @State private var loading = false
  @State private var confirm = false
  private let modes = ["Fast", "Dynamic", "Smooth", "Cinematic", "Custom"]
  var every: Int { [1, 2, 4, 8, interval][mode] }
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 16) {
          if let proposal {
            VideoPlayer(player: player).frame(height: 260).clipShape(.rect(cornerRadius: 18))
            Label("Preview only", systemImage: "eye").foregroundStyle(beatGold).font(.headline)
            Text(
              "Clip speed and linked sound change together. The beat track stays in time. Review titles and captions before applying."
            ).font(.subheadline).foregroundStyle(.secondary)
            ForEach(first...last, id: \.self) { i in
              HStack {
                Text("Clip \(i+1)")
                Spacer()
                Text(String(format: "%.2f×", proposal.clips[i].rate))
                if i < last {
                  Text("→ " + precise(proposal.offset(i + 1) + proposal.overlap(i + 1) / 2))
                    .foregroundStyle(beatGold)
                }
              }.font(.subheadline.monospacedDigit())
            }
            Button("Adjust settings") { reset() }
            Button("Apply sync") { confirm = true }.buttonStyle(.borderedProminent).foregroundStyle(
              ink)
          } else if original.clips.count < 2 {
            Text("Add a second video clip, then choose Sync to align the cut.")
          } else {
            Label(music.name, systemImage: "music.note").foregroundStyle(beatGold).font(.headline)
            if let pair {
              Text("Align cut \(pair+1) to " + precise(beats.first?.time ?? 0)).foregroundStyle(
                beatGold)
            } else {
              Text(
                "Select a continuous range of clips. Tap a thumbnail to start a new selection, then tap the last clip."
              ).font(.subheadline).foregroundStyle(.secondary)
              ScrollView(.horizontal, showsIndicators: false) {
                HStack {
                  ForEach(original.clips.indices, id: \.self) { i in
                    Button {
                      if first == last && i != first {
                        let old = first
                        first = min(old, i)
                        last = max(old, i)
                      } else {
                        first = i
                        last = i
                      }
                    } label: {
                      Thumb(project: original, clip: original.clips[i]).frame(width: 86, height: 68)
                        .overlay(alignment: .bottomLeading) {
                          Text("\(i+1)").font(.caption.bold()).padding(6).background(
                            ink, in: Circle()
                          ).padding(4)
                        }
                        .clipShape(.rect(cornerRadius: 12))
                        .overlay {
                          RoundedRectangle(cornerRadius: 12).stroke(
                            (first...last).contains(i) ? beatGold : .clear, lineWidth: 3)
                        }
                    }
                  }
                }
              }
              HStack {
                Text("Clips \(first+1) – \(last+1)").font(.headline)
                Spacer()
                Button("Select all") {
                  first = 0
                  last = original.clips.count - 1
                }
              }
            }
            VStack(spacing: 12) {
              if pair == nil {
                HStack {
                  Text("Rhythm")
                  Spacer()
                  Picker("Rhythm", selection: $mode) {
                    ForEach(modes.indices, id: \.self) { Text(modes[$0]).tag($0) }
                  }
                }
                if mode == 4 {
                  Stepper("Every \(interval) beats", value: $interval, in: 1...32)
                } else {
                  Text(every == 1 ? "Every beat" : "Every \(every) beats").font(.caption)
                    .foregroundStyle(.secondary)
                }
                Divider()
              }
              HStack {
                Text("Transition")
                Spacer()
                Picker("Transition", selection: $style) {
                  ForEach(BeatTransition.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
              }
            }.padding().background(panel, in: .rect(cornerRadius: 18))
            if style == .flash {
              Text("Flash creates bright pulses at cuts.").foregroundStyle(beatGold)
            }
            Text(
              "Sync retimes the selected clips without dropping footage or changing total length. Existing transitions inside the selection are replaced only when you apply."
            ).font(.footnote).foregroundStyle(.secondary)
            Button {
              loading = true
            } label: {
              Label(loading ? "Preparing…" : "Preview sync", systemImage: "play.fill").font(
                .headline
              )
              .frame(maxWidth: .infinity, minHeight: 48).background(beatGold, in: Capsule())
              .foregroundStyle(ink)
            }.disabled(first == last || loading)
          }
          if !message.isEmpty { Text(message).foregroundStyle(beatGold).font(.subheadline) }
        }.padding().disabled(loading)
      }.background(ink).navigationTitle("Auto Sync").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Cancel") { dismiss() } }
        .onAppear {
          if let pair {
            first = pair
            last = pair + 1
            mode = 0
            style = original.clips[pair].transition
          } else {
            last = original.clips.count - 1
          }
        }
        .onDisappear { player.pause() }
        .task(id: loading) {
          guard loading else { return }
          message = ""
          defer { loading = false }
          do {
            let q = try original.synced(
              first...last, beats: beats, every: every, style: style, music: music)
            let edit = try await Edit.make(q, 540)
            try Task.checkCancellation()
            player.replaceCurrentItem(with: edit.item())
            await player.seek(
              to: time(q.offset(first)), toleranceBefore: .zero, toleranceAfter: .zero)
            try Task.checkCancellation()
            proposal = q
            player.play()
          } catch { message = error.localizedDescription }
        }
        .confirmationDialog(
          "Apply timing and transitions to clips \(first+1) – \(last+1)?", isPresented: $confirm
        ) {
          Button("Apply as one edit") {
            guard let proposal else { return }
            do {
              try s.applySync(proposal, original: original)
              dismiss()
            } catch { message = error.localizedDescription }
          }
        }
    }.tint(beatGold).preferredColorScheme(.dark)
  }
  func reset() {
    player.pause()
    player.replaceCurrentItem(with: nil)
    proposal = nil
    message = ""
  }
}

// A cut drag opens a preview for the neighboring pair. Only Apply writes the draft.
struct BeatCutHandles: View {
  let s: Session
  let origin: Double
  let unit: Double
  let beats: [Beat]
  struct Target: Identifiable {
    var id: Int
    var time: Double
  }
  @State private var target: Target?
  @State private var dragging: Int?
  var body: some View {
    GeometryReader { g in
      ForEach(s.p.clips.indices.dropLast(), id: \.self) { i in
        let center = s.p.offset(i + 1) + s.p.overlap(i + 1) / 2
        let x = (center - origin) * unit
        if x > 0 && x < g.size.width {
          Image(systemName: "arrow.left.and.right")
            .font(.system(size: 10, weight: .heavy)).foregroundStyle(ink)
            .frame(width: 21, height: 26).background(beatGold, in: .rect(cornerRadius: 7))
            .frame(width: 30, height: 32).contentShape(Rectangle())
            .offset(x: x - 15, y: 31)
            .accessibilityLabel("Drag cut \(i+1) to a beat")
            .gesture(
              DragGesture(minimumDistance: 3, coordinateSpace: .named("waveTracks"))
                .onChanged { v in
                  if dragging == nil {
                    s.pause()
                    dragging = i
                  }
                  let t = center + v.translation.width / unit
                  let hit = s.nearestBeat(t, tolerance: 18 / unit)
                  if hit != nil && hit != s.beatGuide {
                    UISelectionFeedbackGenerator().selectionChanged()
                  }
                  s.beatGuide = hit
                }.onEnded { _ in
                  if let beat = s.beatGuide { target = Target(id: i, time: beat) }
                  dragging = nil
                  s.beatGuide = nil
                })
        }
      }
    }
    .sheet(item: $target) { pick in
      if let a = s.rhythmTrack {
        SyncStudio(
          s: s, original: s.p, music: a, beats: beats.filter { abs($0.time - pick.time) < 0.001 },
          pair: pick.id)
      }
    }.onDisappear { if dragging != nil { s.beatGuide = nil } }
  }
}
