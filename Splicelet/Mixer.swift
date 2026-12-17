import AVFoundation
import PhotosUI
import SwiftUI

func peaks(_ url: URL) async -> [Float] {
  let values = await waveform(url)
  let scale = max(0.001, values.max() ?? 1)
  return values.map { sqrt($0 / scale) }
}

// Keep project order so appending a sound never moves an existing clip.
// Rows are only a projection of the viewport, never part of the saved edit.
func audioRows(_ sounds: [Sound], from lower: Double, to upper: Double) -> [[Sound]] {
  var rows = [[Sound]]()
  for sound in sounds where sound.end > lower && sound.at < upper {
    if let i = rows.firstIndex(where: { row in
      row.allSatisfy { $0.end <= sound.at + 1e-9 || sound.end <= $0.at + 1e-9 }
    }) {
      rows[i].append(sound)
    } else {
      rows.append([sound])
    }
  }
  return rows
}

struct Lane: View {
  let s: Session, a: Sound, w: Double, tint: Color, origin: Double, span: Double
  @State var samples = [Float]()
  @State var draft: Sound?
  @State var edge = 0
  @State var moving = false
  var body: some View {
    let c = draft ?? a
    let scale = w / span
    let selected = s.active?.id == a.id
    let x = (c.at - origin) * scale
    let end = (c.end - origin) * scale
    let left = max(0, x)
    let right = min(w, end)
    let visible = max(0, right - left)
    ZStack(alignment: .leading) {
      Color.clear.allowsHitTesting(false)
      if visible > 0 {
        ZStack(alignment: .topLeading) {
          RoundedRectangle(cornerRadius: 9).fill(tint.opacity(selected ? 0.26 : 0.13))
          Canvas { ctx, size in
            guard !samples.isEmpty else { return }
            let count = Double(samples.count)
            var curve = Path()
            for dx in stride(from: 0.0, to: visible, by: 2.5) {
              let local = (dx + left - x) / scale
              let k = max(0, min(samples.count - 1, Int((c.start + local) / c.length * count)))
              let next = max(
                k + 1, min(samples.count, Int((c.start + local + 2.5 / scale) / c.length * count)))
              let v = Double(samples[k..<next].max() ?? 0)
              let gain = c.gain(local, c.duration)
              let h = max(1.4, v * 34 * sqrt(gain))
              ctx.fill(
                Path(
                  roundedRect: CGRect(x: dx, y: 36 - h / 2, width: 1.7, height: h),
                  cornerRadius: 0.8), with: .color(tint))
              let pt = CGPoint(x: dx, y: 52 - 33 * gain)
              if dx == 0 { curve.move(to: pt) } else { curve.addLine(to: pt) }
            }
            if !c.keys.isEmpty || c.fadeIn > 0 || c.fadeOut > 0 {
              ctx.stroke(curve, with: .color(.white.opacity(0.8)), lineWidth: 1.3)
              for key in c.keys {
                let local = key.x - c.start
                guard local >= 0, local <= c.duration else { continue }
                let pt = CGPoint(
                  x: x - left + local * scale, y: 52 - 33 * c.gain(local, c.duration))
                ctx.fill(
                  Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 8, height: 8)),
                  with: .color(.white))
              }
            }
          }.allowsHitTesting(false)
          HStack(spacing: 4) {
            Image(
              systemName: c.locked == true
                ? "lock.fill" : c.muted ? "speaker.slash.fill" : s.isLinked(a) ? "link" : "waveform"
            )
            Text(moving ? precise(edge < 0 ? c.at : edge > 0 ? c.end : c.at) : c.name).lineLimit(1)
            Spacer(minLength: 0)
            if visible > 152 { Text(String(format: "%.2fs", c.duration)).monospacedDigit() }
          }.font(.system(size: 11, weight: .semibold)).foregroundStyle(tint).padding(
            .horizontal, selected ? 18 : 7
          ).padding(.top, 4)
        }.frame(width: visible, height: 58).clipped()
          .opacity(c.muted || (s.soloID != nil && s.soloID != c.id) ? 0.45 : 1)
          .contentShape(Rectangle()).onTapGesture { loc in choose(origin + (left + loc.x) / scale) }
          .gesture(drag(0, scale), including: c.locked == true ? .none : .all)
          .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(selected ? tint : .clear, lineWidth: 1.5)
              .allowsHitTesting(false)
          }
          .overlay(alignment: .leading) {
            if selected && c.locked != true && x >= -0.5 && visible > 54 { grip(-1, scale) }
          }
          .overlay(alignment: .trailing) {
            if selected && c.locked != true && end <= w + 0.5 && visible > 54 { grip(1, scale) }
          }
          .contextMenu {
            Button("Copy") { s.clipboard = a }
            Button(s.soloID == a.id ? "End solo" : "Solo") { s.solo(a) }
            Button(a.locked == true ? "Unlock" : "Lock") {
              var b = a
              b.locked = a.locked != true
              s.update(b)
            }
            if a.locked != true { Button("Delete audio", role: .destructive) { s.deleteSound(a) } }
          }
          .offset(x: left)
      }
    }.frame(width: w, height: 58).clipped()
      .task(id: a.file) { samples = await peaks(s.p.folder.appendingPathComponent(a.file)) }
  }
  func choose(_ t: Double) {
    s.pause()
    s.selectedSound = a.id
    s.seek(t)
    s.followPlayhead()
  }
  func grip(_ side: Int, _ scale: Double) -> some View {
    RoundedRectangle(cornerRadius: 5).fill(tint).frame(width: 13, height: 48).overlay {
      Capsule().fill(.black.opacity(0.65)).frame(width: 2.5, height: 19)
    }.frame(width: 27, height: 58, alignment: side < 0 ? .leading : .trailing).contentShape(
      Rectangle()
    ).highPriorityGesture(drag(side, scale))
  }
  func drag(_ side: Int, _ scale: Double) -> some Gesture {
    DragGesture(minimumDistance: 4, coordinateSpace: .global).onChanged { v in
      guard abs(v.translation.width) > abs(v.translation.height) || moving else { return }
      s.pause()
      s.selectedSound = a.id
      edge = side
      moving = true
      let d = v.translation.width / scale
      let raw = (side == 1 ? a.end : a.at) + d
      let t = s.snapTime(raw, for: a, tolerance: 6 / scale)
      var b = a
      if side == 0 {
        let r = s.snapTime(raw + a.duration, for: a, tolerance: 6 / scale) - a.duration
        b.at = max(0, min(s.p.duration - 0.04, abs(t - raw) > 0.00001 ? t : r))
      } else {
        b = a.trimmed(side < 0, to: t, limit: s.p.duration)
      }
      draft = b
    }.onEnded { _ in
      if let draft {
        s.commit(draft)
        if side != 0 {
          s.seek(side < 0 ? draft.at : draft.end)
          s.followPlayhead()
        }
      }
      draft = nil
      moving = false
    }
  }
}
struct Mixer: View {
  let s: Session
  @Binding var importing: Bool
  @Binding var expanded: Bool
  var close: () -> Void
  @State var scale = 1.0
  @State var base: Double?
  @State var pinch: Double?
  @State var panelIndex = 0
  @State var mark: Double?
  @State var audioURL: URL?
  @State var countdown = 0
  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 14) {
        Button(action: close) {
          Label("Done", systemImage: "chevron.left").font(.subheadline.bold())
        }
        Spacer()
        Button {
          s.snapping.toggle()
        } label: {
          Label("Snap", systemImage: "scope").font(.caption.bold()).foregroundStyle(
            s.snapping ? lime : .gray)
        }.accessibilityLabel("Snap to edits")
        Button {
          withAnimation { expanded.toggle() }
        } label: {
          Image(
            systemName: expanded
              ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
        }.accessibilityLabel("Expand audio")
        Menu {
          Button("Auto captions", systemImage: "captions.bubble") {
            s.pause()
            s.showCaptions = true
          }
          Button("Audio or video from Files", systemImage: "folder") {
            s.pause()
            importing = true
          }
          Button("Extract from video", systemImage: "film") {
            s.pause()
            s.pickAudioVideo = true
          }
          Button("Record voiceover", systemImage: "mic") {
            s.pause()
            countdown = 3
          }
          Button("Paste at playhead", systemImage: "doc.on.clipboard") { s.pasteSound() }.disabled(
            s.clipboard == nil)
          Button("Export mix as M4A", systemImage: "square.and.arrow.up") {
            Task { await shareMix() }
          }
        } label: {
          Label("Audio", systemImage: "plus").font(.subheadline.bold()).padding(.horizontal, 12)
            .frame(height: 32).background(lime, in: Capsule()).foregroundStyle(.black)
        }
      }.tint(.white)
      HStack(spacing: 12) {
        Text(precise(s.position)).foregroundStyle(lime)
        Spacer()
        Button {
          s.pause()
          s.seek(s.active?.at ?? 0)
          s.followPlayhead()
        } label: {
          Image(systemName: "backward.end.fill")
        }
        Button {
          s.toggle()
        } label: {
          Image(systemName: s.playing ? "pause.fill" : "play.fill").frame(width: 38, height: 38)
            .background(.white, in: Circle()).foregroundStyle(.black)
        }.disabled(!s.ready)
        Button {
          s.pause()
          s.seek(s.active?.end ?? s.p.duration)
          s.followPlayhead()
        } label: {
          Image(systemName: "forward.end.fill")
        }
        Spacer()
        Text(precise(s.p.duration)).foregroundStyle(.secondary)
      }.font(.system(size: 13, weight: .semibold, design: .monospaced)).tint(.white)
      tracks.frame(height: expanded ? nil : 205)
      HStack(spacing: 12) {
        Button {
          scale = max(1, scale / 2)
        } label: {
          Image(systemName: "minus.magnifyingglass")
        }
        Text(String(format: "%.1f×", scale)).font(.caption.monospacedDigit()).frame(minWidth: 30)
        Button {
          scale = min(256, scale * 2)
        } label: {
          Image(systemName: "plus.magnifyingglass")
        }
        Spacer()
        if let a = s.active {
          Button {
            s.audition(a, mark: mark)
          } label: {
            Label(mark == nil ? "Loop" : "Range", systemImage: "repeat").foregroundStyle(
              s.loopRange == nil ? .white : lime)
          }.disabled(!s.ready)
          Button {
            s.solo(a)
          } label: {
            Label("Solo", systemImage: "headphones").foregroundStyle(
              s.soloID == a.id ? lime : .white)
          }
        }
      }.font(.caption.bold()).tint(.white).frame(height: 25)
      AudioPanel(s: s, tab: $panelIndex, mark: $mark).frame(height: 184)
    }
    .onChange(of: s.audioNotice) {
      if !s.audioNotice.isEmpty {
        panelIndex = 0
        mark = nil
      }
    }
    .onChange(of: panelIndex) { mark = nil }
    .overlay {
      if countdown > 0 {
        ZStack {
          ink.opacity(0.94)
          VStack(spacing: 16) {
            Text("Voiceover").font(.headline)
            Text("\(countdown)").font(.system(size: 64, weight: .bold)).foregroundStyle(lime)
            Button("Cancel") { countdown = 0 }
          }
        }.task {
          while countdown > 0 {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard countdown > 0 else { return }
            countdown -= 1
          }
          await s.beginVoiceover()
        }
      }
    }
    .sheet(isPresented: Binding(get: { audioURL != nil }, set: { if !$0 { audioURL = nil } })) {
      if let url = audioURL {
        VStack(spacing: 24) {
          Image(systemName: "waveform.circle.fill").font(.largeTitle).foregroundStyle(lime)
          Text("Audio mix ready").font(.title2.bold())
          ShareLink(item: url) { Label("Share or save M4A", systemImage: "square.and.arrow.up") }
        }.presentationDetents([.medium])
      }
    }
  }
  func shareMix() async {
    s.pause()
    s.busy = "Exporting audio…"
    defer { s.busy = "" }
    do {
      let edit = try await Edit.make(s.p, 540)
      audioURL = try await AudioFiles.m4a(edit.asset, mix: edit.audio)
    } catch { s.error = error.localizedDescription }
  }
  var tracks: some View {
    GeometryReader { g in
      let w = g.size.width
      let span = max(0.08, s.p.duration / scale)
      let origin = s.position - span / 2
      let unit = w / span
      let sounds = s.lanes
      let rows = audioRows(sounds, from: origin, to: origin + span)
      VStack(spacing: 5) {
        Canvas { ctx, size in
          let dt = pow(10, floor(log10(span / 4)))
          let step = dt * (span / dt > 22 ? 5 : span / dt > 10 ? 2 : 1)
          for i in -1...70 {
            let t = floor(origin / step) * step + Double(i) * step / 5
            guard t >= 0, t <= s.p.duration else { continue }
            let x = (t - origin) * unit
            ctx.fill(
              Path(CGRect(x: x, y: 18, width: 1, height: i % 5 == 0 ? 7 : 3)), with: .color(.gray))
            if i % 5 == 0 {
              ctx.draw(
                Text(String(format: span < 1 ? "%.3f" : "%.2f", t)).font(
                  .system(size: 10, design: .monospaced)
                ).foregroundColor(.secondary), at: CGPoint(x: x, y: 8))
            }
          }
          for t in s.markers {
            ctx.fill(
              Path(CGRect(x: (t - origin) * unit, y: 17, width: 2, height: 8)),
              with: .color(.orange))
          }
        }.frame(height: 26)
        ZStack(alignment: .leading) {
          RoundedRectangle(cornerRadius: 7).fill(panel)
          ForEach(Array(s.p.clips.enumerated()), id: \.element.id) { i, c in
            let x = (s.p.offset(i) + s.p.overlap(i) - origin) * unit
            let end = x + (c.duration - s.p.overlap(i)) * unit
            if end > 0 && x < w {
              HStack(spacing: 5) {
                Thumb(project: s.p, clip: c).frame(width: 40, height: 32)
                Text("Video \(i+1)").font(.caption2.bold()).lineLimit(1)
                Spacer(minLength: 0)
              }
              .frame(width: max(1, min(end, w) - max(0, x)), height: 32).background(panel)
              .clipShape(.rect(cornerRadius: 6)).offset(x: max(0, x))
            }
          }
        }.frame(width: w, height: 32).clipped()
          .overlay {
            Color.clear.contentShape(Rectangle()).onTapGesture { loc in
              s.pause()
              s.seek(origin + loc.x / unit)
              s.followPlayhead()
            }
          }
        if sounds.isEmpty {
          Text("Tap + Audio to add a recording, music or video sound.").foregroundStyle(.secondary)
            .font(.subheadline).multilineTextAlignment(.center).frame(
              maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ScrollView {
            LazyVStack(spacing: 4) {
              ForEach(rows.indices, id: \.self) { i in
                ZStack(alignment: .leading) {
                  RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.035))
                  ForEach(rows[i]) { a in
                    Lane(
                      s: s, a: a, w: w, tint: [lilac, lime, .cyan, .orange, .pink][i % 5],
                      origin: origin, span: span
                    )
                    .zIndex(s.selectedSound == a.id ? 1 : 0)
                  }
                }.frame(width: w, height: 58)
              }
            }
          }
        }
      }.overlay(alignment: .leading) {
        if let mark {
          let l = max(0, min(w, (mark - origin) * unit))
          let r = w / 2
          Rectangle().fill(.orange.opacity(0.13)).frame(width: abs(l - r)).offset(x: min(l, r))
            .allowsHitTesting(false)
          Rectangle().fill(.orange).frame(width: 2).offset(x: l).allowsHitTesting(false)
        }
      }.overlay(alignment: .top) {
        VStack(spacing: 0) {
          RoundedRectangle(cornerRadius: 2).fill(lime).frame(width: 10, height: 8)
          Rectangle().fill(lime).frame(width: 1.5)
        }.allowsHitTesting(false)
      }
      .background(Color.white.opacity(0.018), in: .rect(cornerRadius: 10))
      .overlay(alignment: .top) {
        Color.clear.frame(height: 63).contentShape(Rectangle()).gesture(
          DragGesture(minimumDistance: 2).onChanged { v in
            if base == nil {
              s.pause()
              base = s.position
            }
            s.seek((base ?? s.position) - v.translation.width / unit)
            s.followPlayhead()
          }.onEnded { _ in base = nil }
        ).onTapGesture { loc in
          s.pause()
          s.seek(origin + loc.x / unit)
          s.followPlayhead()
        }
      }
      .simultaneousGesture(
        MagnifyGesture().onChanged { v in
          if pinch == nil { pinch = scale }
          scale = min(256, max(1, (pinch ?? 1) * v.magnification))
        }.onEnded { _ in pinch = nil })
    }
  }
}
