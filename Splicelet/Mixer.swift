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
  let s: Session, a: Sound, w: Double, origin: Double, span: Double
  let height: Double
  let selected: Bool
  @Binding var panelIndex: Int
  @Binding var selectionMode: Bool
  @Binding var expanded: Bool
  @Binding var hud: String
  @Binding var loupe: [Float]
  let reorder: (Int) -> Void
  let scroll: (Double) -> Double
  @AppStorage var category: String
  @State private var samples = [Float]()
  @State private var draft: Sound?
  @State private var snapped = false
  @State private var handle = 0
  @State private var vertical = 0.0
  @State private var scrolled = 0.0
  @State private var edgeTask: Task<Void, Never>?
  @State private var direction = 0
  @State private var displacement = 0.0
  @State private var isDragging = false
  @GestureState private var touching = false
  var role: AudioRole { AudioRole(rawValue: category) ?? a.defaultRole }
  var tint: Color { a.hue.map { Color(hue: $0, saturation: 0.7, brightness: 1) } ?? role.tint }
  var editing: Bool {
    !selectionMode && selected && panelIndex == 1 && a.locked != true && a.volumeLocked != true
  }
  var body: some View {
    let c = draft ?? a
    let timelineWidth = max(1, w)
    let scale = timelineWidth / span
    let startTime = c.at - origin
    let endTime = c.end - origin
    let x = startTime * scale
    let end = endTime * scale
    let left = max(0.0, x)
    let unclipped = min(timelineWidth, end) - left
    let visible = isDragging ? max(1.0, unclipped) : max(0.0, unclipped)
    let local = (left - x) / scale
    ZStack(alignment: .leading) {
      Color.clear.allowsHitTesting(false)
      if visible > 0 {
        VStack(spacing: 0) {
          HStack(spacing: 4) {
            Image(
              systemName: c.locked == true
                ? "lock.fill" : s.isMuted(c) ? "speaker.slash.fill" : role.icon)
            Text(c.name).lineLimit(1)
            Spacer(minLength: 0)
            if visible > 162 { Text(String(format: "%.2fs", c.duration)).monospacedDigit() }
            if !selectionMode && selected && visible > 110 && c.locked != true {
              Image(systemName: "arrow.up.arrow.down").frame(width: 24, height: 21)
                .overlay {
                  WavePan(
                    verticalOnly: true,
                    changed: { _, d in
                      s.pause()
                      vertical = d.height
                      hud = "Move row  " + (vertical < 0 ? "↑" : "↓")
                    },
                    finish: { done in
                      let offset = Int((vertical / (height + 4)).rounded())
                      vertical = 0
                      hud = ""
                      if done && offset != 0 { reorder(offset) }
                    })
                }.accessibilityLabel("Drag to reorder row")
            }
          }.font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            .padding(.horizontal, selected && !editing ? 19 : 7).frame(height: 21)
          WavePlot(
            sound: c, samples: samples, tint: tint, start: local, unit: scale, editing: editing,
            showEnergy: panelIndex == 2 && selected
          )
          .overlay {
            if editing {
              EnvelopeSurface(s: s, a: a, start: local, unit: scale, draft: $draft, readout: $hud)
            }
          }
        }
        .frame(width: visible, height: height)
        .background(
          LinearGradient(
            colors: [tint.opacity(selected ? 0.29 : 0.17), tint.opacity(0.09)], startPoint: .top,
            endPoint: .bottom)
        )
        .clipShape(.rect(cornerRadius: 9))
        .opacity(s.isMuted(c) || (s.soloID != nil && s.soloID != c.id) ? 0.42 : 1)
        .overlay(alignment: .topTrailing) {
          if s.selectedSounds.contains(a.id) {
            Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(lime).padding(
              7)
          }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { loc in
          if selectionMode {
            s.toggleSelection(a)
            return
          }
          choose(origin + (left + loc.x) / scale)
          expanded = true
          panelIndex = 1
        }
        .onTapGesture { loc in
          if selectionMode {
            s.toggleSelection(a)
          } else if !editing || loc.y < 21 {
            choose(origin + (left + loc.x) / scale)
          }
        }
        .gesture(
          drag(0, scale),
          including: c.locked == true || c.positionLocked == true || editing ? .subviews : .all
        )
        .overlay {
          RoundedRectangle(cornerRadius: 9).strokeBorder(
            selected ? tint : tint.opacity(0.22), lineWidth: selected ? 1.6 : 0.7
          ).allowsHitTesting(false)
        }
        .overlay(alignment: .leading) {
          if !selectionMode && selected && !editing && c.locked != true && c.positionLocked != true
            && ((x >= -0.5 && visible > 54) || (isDragging && handle == -1))
          {
            grip(-1, scale)
          }
        }
        .overlay(alignment: .trailing) {
          if !selectionMode && selected && !editing && c.locked != true && c.positionLocked != true
            && ((end <= w + 0.5 && visible > 54) || (isDragging && handle == 1))
          {
            grip(1, scale)
          }
        }
        .contextMenu {
          Menu("Track color", systemImage: "paintpalette") {
            ForEach(AudioRole.allCases, id: \.self) { item in
              Button(item.rawValue, systemImage: item.icon) { category = item.rawValue }
            }
          }
          Button("Select", systemImage: "checkmark.circle") {
            selectionMode = true
            s.toggleSelection(a)
          }
          Button("Copy", systemImage: "doc.on.doc") { s.clipboard = a }
          Button(s.soloID == a.id ? "End solo" : "Solo", systemImage: "headphones") { s.solo(a) }
          Button(a.locked == true ? "Unlock" : "Lock", systemImage: "lock") {
            var b = a
            b.locked = a.locked != true
            s.update(b)
          }
          if a.locked != true {
            Button("Delete audio", systemImage: "trash", role: .destructive) { s.deleteSound(a) }
          }
        }
        .offset(x: left, y: max(-10, min(10, vertical)))
      }
    }.frame(width: w, height: height).clipped()
      .task(id: a.file) {
        let data = await WaveBank.shared.values(s.p.folder.appendingPathComponent(a.file))
        if !Task.isCancelled { samples = data }
      }
      .onChange(of: touching) {
        if !touching && isDragging { stopDrag() }
      }
      .onDisappear { stopDrag() }
  }
  func choose(_ t: Double) {
    s.pause()
    s.selectedSound = a.id
    s.seek(t)
    s.followPlayhead()
  }
  func grip(_ side: Int, _ scale: Double) -> some View {
    RoundedRectangle(cornerRadius: 6).fill(tint).frame(width: 16, height: height - 6)
      .overlay { Capsule().fill(ink.opacity(0.75)).frame(width: 2.5, height: 18) }
      .frame(width: 32, height: height, alignment: side < 0 ? .leading : .trailing).contentShape(
        Rectangle()
      )
      .highPriorityGesture(drag(side, scale))
  }
  func updateDrag(_ side: Int, _ scale: Double) {
    let d = displacement / scale + scrolled
    let raw = (side == 1 ? a.end : a.at) + d
    let skip = side == 0 ? Set(s.moving(a).map(\.id)) : [a.id]
    let t = s.snapTime(raw, for: a, tolerance: 7 / scale, excluding: skip)
    var b = a
    var hit = abs(t - raw) > 0.00001
    if side == 0 {
      let r =
        s.snapTime(raw + a.duration, for: a, tolerance: 7 / scale, excluding: skip) - a.duration
      b.at = max(0, min(s.p.duration - 0.04, hit ? t : r))
      hit = hit || abs(r - raw) > 0.00001
    } else {
      b = a.trimmed(side < 0, to: t, limit: s.p.duration)
      let center = b.start + (side < 0 ? 0 : b.duration)
      let factor = Double(samples.count) / max(0.001, b.length)
      loupe = (-26...26).map { i in
        let k = Int((center + Double(i) * min(0.008, 0.35 / scale)) * factor)
        return samples.indices.contains(k) ? samples[k] : 0
      }
    }
    if hit && !snapped { UISelectionFeedbackGenerator().selectionChanged() }
    s.beatGuide = hit ? (side == 1 || (side == 0 && t == raw) ? b.end : b.at) : nil
    snapped = hit
    draft = b
    hud = (hit ? "Snap  " : "") + precise(side == 1 ? b.end : b.at) + "  •  " + precise(b.duration)
  }
  func stopDrag() {
    edgeTask?.cancel()
    edgeTask = nil
    direction = 0
    scrolled = 0
    snapped = false
    if isDragging { s.beatGuide = nil }
    if isDragging || vertical != 0 {
      hud = ""
      loupe = []
    }
    isDragging = false
    draft = nil
  }
  func drag(_ side: Int, _ scale: Double) -> some Gesture {
    DragGesture(minimumDistance: 4, coordinateSpace: .named("waveTracks"))
      .updating($touching) { _, value, _ in value = true }
      .onChanged { v in
        guard abs(v.translation.width) > abs(v.translation.height) || isDragging else { return }
        if !isDragging {
          s.pause()
          s.selectedSound = a.id
          handle = side
          isDragging = true
        }
        displacement = v.translation.width
        updateDrag(side, scale)
        let sign = v.location.x < 19 ? -1 : v.location.x > w - 19 ? 1 : 0
        if direction != sign {
          direction = sign
          edgeTask?.cancel()
          if sign != 0 {
            edgeTask = Task {
              try? await Task.sleep(for: .milliseconds(280))
              while !Task.isCancelled && isDragging {
                let delta = scroll(Double(sign) * span * 0.012)
                if delta == 0 { break }
                scrolled += delta
                updateDrag(side, scale)
                try? await Task.sleep(for: .milliseconds(33))
              }
            }
          }
        }
      }.onEnded { _ in
        if let draft, isDragging, draft != a {
          if side == 0 {
            do {
              s.apply(try s.arrange(.move(draft.at - a.at), s.moving(a)), s.index, jump: false)
            } catch { s.error = error.localizedDescription }
          } else {
            s.commit(draft)
          }
          if side != 0 {
            s.seek(side < 0 ? draft.at : draft.end)
            s.followPlayhead()
          }
        }
        stopDrag()
      }
  }
}
// The ruler moves the playhead. Only the portion past a visible edge scrolls
// the viewport. At 1x the entire project stays in view.
struct TimelineWindow {
  let duration: Double
  let span: Double
  let unit: Double
  let origin: Double

  init(duration: Double, zoom: Double, width: Double, position: Double, preferred: Double?) {
    self.duration = duration
    span = max(0.001, min(duration, max(0.08, duration / max(1, zoom))))
    unit = max(1, width) / max(0.001, span)
    let start = preferred ?? (position - span / 2)
    origin = max(0, min(duration - span, position, max(position - span, start)))
  }

  func visibleStart(at position: Double) -> Double {
    max(0, min(duration - span, position, max(position - span, origin)))
  }

  func scrub(from position: Double, pixels: Double) -> Double {
    max(0, min(duration, position + pixels / unit))
  }
}
struct Mixer: View {
  let s: Session
  @Binding var importing: Bool
  @Binding var expanded: Bool
  var close: () -> Void
  @State var scale = 1.0
  @State private var lastDrag = 0.0
  @GestureState private var scrubbing = false
  @State private var windowStart: Double?
  @State var pinch: Double?
  @State var panelIndex = 0
  @State var mark: Double?
  @State var audioURL: URL?
  @State var countdown = 0
  @State private var hud = ""
  @State private var loupe = [Float]()
  @State private var rowOrder = [UUID]()
  @State private var frozen: [[Sound]]?
  @State private var selectMode = false
  @State private var layout = AudioLayout()
  @Environment(\.scenePhase) private var phase
  var layoutKey: String { "audio.layout." + s.p.id.uuidString }
  func remember() {
    layout.order = rowOrder
    layout.zoom = scale
    layout.fit = scale == 1
    layout.playhead = s.position
    if let data = try? JSONEncoder().encode(layout) {
      UserDefaults.standard.set(data, forKey: layoutKey)
    }
  }
  @AppStorage("audio.rowHeight") private var size = 1
  private var rowHeight: Double {
    panelIndex == 1 ? max(92, Double(44 + size * 18)) : Double(44 + size * 18)
  }
  private func orderedRows(_ sounds: [Sound], _ origin: Double, _ span: Double) -> [[Sound]] {
    if let frozen { return frozen }
    if rowOrder.isEmpty { return audioRows(sounds, from: origin, to: origin + span) }
    let preferred = rowOrder.compactMap { id in sounds.first { $0.id == id } }
    return audioRows(
      preferred + sounds.filter { !rowOrder.contains($0.id) }, from: origin, to: origin + span)
  }
  private func trackRow(
    _ row: [Sound], _ i: Int, _ rows: [[Sound]], _ width: Double, _ origin: Double, _ span: Double,
    _ active: UUID?
  ) -> some View {
    ZStack(alignment: .leading) {
      RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.035))
      ForEach(row) { a in
        Lane(
          s: s, a: a, w: width, origin: origin, span: span, height: rowHeight,
          selected: selectMode ? s.selectedSounds.contains(a.id) : active == a.id,
          panelIndex: $panelIndex, selectionMode: $selectMode, expanded: $expanded, hud: $hud,
          loupe: $loupe,
          reorder: { offset in
            var ordered = rows
            let target = min(rows.count - 1, max(0, i + offset))
            ordered.insert(ordered.remove(at: i), at: target)
            rowOrder = ordered.flatMap { $0.map(\.id) }
            UISelectionFeedbackGenerator().selectionChanged()
          },
          scroll: { delta in
            guard scale > 1 else { return 0 }
            let old = windowStart ?? origin
            let next = max(0, min(s.p.duration - span, old + delta))
            guard next != old else { return 0 }
            if frozen == nil { frozen = rows }
            windowStart = next
            s.seek(s.position + next - old)
            return next - old
          }, category: AppStorage(wrappedValue: "", "audio.role." + a.id.uuidString)
        )
        .zIndex(active == a.id ? 1 : 0)
      }
    }.frame(width: width, height: rowHeight)
  }
  var body: some View {
    VStack(spacing: 8) {
      HStack(spacing: 10) {
        Button(action: close) {
          Label("Done", systemImage: "chevron.left").font(.subheadline.bold())
        }
        Spacer()
        Button {
          selectMode.toggle()
          s.pause()
          s.selectedSounds.removeAll()
          if selectMode, let a = s.active { s.selectedSounds = [a.id] }
        } label: {
          Label("Arrange", systemImage: "checklist").font(.caption.bold()).foregroundStyle(
            selectMode ? lime : .white)
        }.accessibilityLabel("Arrange audio")
        Button {
          s.snapping.toggle()
        } label: {
          Image(systemName: "scope").font(.body.bold()).frame(width: 30, height: 32)
            .foregroundStyle(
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
          Label("Audio", systemImage: "plus").font(.subheadline.bold()).fixedSize().padding(
            .horizontal, 10
          )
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
      LevelMeter(s: s)
      tracks.frame(height: expanded ? nil : (panelIndex == 1 ? 226 : 205))
        .overlay(alignment: .top) {
          if !hud.isEmpty {
            HStack(spacing: 8) {
              if !loupe.isEmpty {
                Canvas { ctx, sz in
                  for (i, v) in loupe.enumerated() {
                    let h = max(1, sqrt(Double(v)) * 26)
                    ctx.fill(
                      Path(CGRect(x: Double(i) * 2, y: (28 - h) / 2, width: 1.5, height: h)),
                      with: .color(.white))
                  }
                }.frame(width: 106, height: 28).overlay { Rectangle().fill(lime).frame(width: 2) }
              }
              Text(hud).font(.caption.bold().monospacedDigit()).foregroundStyle(lime)
            }.padding(.horizontal, 12).padding(.vertical, 6).background(ink, in: Capsule())
              .overlay { Capsule().stroke(lime.opacity(0.4)) }.allowsHitTesting(false)
          }
        }
        .onChange(of: hud) { if hud.isEmpty { frozen = nil } }
      HStack(spacing: 12) {
        Button {
          windowStart = nil
          scale = max(1, scale / 2)
        } label: {
          Image(systemName: "minus.magnifyingglass")
        }
        Text(String(format: "%.1f×", scale)).font(.caption.monospacedDigit()).frame(minWidth: 30)
        Button {
          windowStart = nil
          scale = min(256, scale * 2)
        } label: {
          Image(systemName: "plus.magnifyingglass")
        }
        Menu {
          Picker("Track height", selection: $size) {
            Text("Compact").tag(0)
            Text("Standard").tag(1)
            Text("Tall").tag(2)
          }
          Button("Fit project", systemImage: "arrow.left.and.right") {
            scale = 1
            windowStart = nil
          }
          Button("Reset row order", systemImage: "arrow.counterclockwise") { rowOrder = [] }
        } label: {
          Image(systemName: "rectangle.expand.vertical").frame(width: 26, height: 26)
        }
        .accessibilityLabel("Timeline layout")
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
      if selectMode {
        ArrangePanel(s: s, layout: $layout, selecting: $selectMode).frame(height: 184)
      } else {
        AudioPanel(s: s, tab: $panelIndex, mark: $mark).frame(height: 184)
      }
    }
    .onAppear {
      if let data = UserDefaults.standard.data(forKey: layoutKey),
        let saved = try? JSONDecoder().decode(AudioLayout.self, from: data)
      {
        layout = saved
        rowOrder = saved.order
        scale = saved.zoom
        windowStart = nil
        if s.position == 0 && !s.playing {
          s.seek(saved.playhead)
          s.followPlayhead()
        }
      }
    }
    .onDisappear {
      remember()
      s.selectedSounds.removeAll()
    }
    .onChange(of: phase) { if phase != .active { remember() } }
    .onChange(of: s.audioNotice) {
      if !s.audioNotice.isEmpty {
        panelIndex = 0
        mark = nil
      }
    }
    .onChange(of: panelIndex) {
      mark = nil
      hud = ""
      loupe = []
    }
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
  private func scrubGesture(_ window: TimelineWindow) -> some Gesture {
    DragGesture(minimumDistance: 2, coordinateSpace: .named("waveTracks"))
      .updating($scrubbing) { _, active, _ in active = true }
      .onChanged { v in
        guard pinch == nil else { return }
        if lastDrag == 0 { s.pause() }
        let delta = v.translation.width - lastDrag
        lastDrag = v.translation.width
        s.seek(window.scrub(from: s.position, pixels: delta))
        windowStart = window.visibleStart(at: s.position)
        s.followPlayhead()
      }.onEnded { _ in lastDrag = 0 }
  }
  var tracks: some View {
    GeometryReader { g in
      let w = g.size.width
      let window = TimelineWindow(
        duration: s.p.duration, zoom: scale, width: w, position: s.position, preferred: windowStart)
      let span = window.span
      let origin = window.origin
      let unit = window.unit
      let sounds = s.lanes.filter { a in
        !layout.hidden.contains(a.id) && a.groupID.map(layout.collapsed.contains) != true
      }
      let rows = orderedRows(sounds, origin, span)
      let active = s.active?.id
      let cursor = (s.position - origin) * unit
      let rhythm = s.beats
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
        if sounds.isEmpty {
          Text(
            s.lanes.isEmpty
              ? "Tap + Audio to add a recording, music or video sound."
              : "Tracks hidden. Open Arrange to show them."
          ).foregroundStyle(.secondary)
            .font(.subheadline).multilineTextAlignment(.center).frame(
              maxWidth: .infinity, maxHeight: .infinity)
        } else {
          ScrollView {
            LazyVStack(spacing: 4) {
              ForEach(rows.indices, id: \.self) { i in
                trackRow(rows[i], i, rows, w, origin, span, active)
              }
            }
          }
        }
      }.overlay(alignment: .topLeading) {
        if let guide = s.beatGuide {
          Rectangle().fill(lime.opacity(0.85)).frame(width: 1.5).offset(x: (guide - origin) * unit)
            .allowsHitTesting(false)
        }
        BeatGuides(
          beats: rhythm, origin: origin, unit: unit, position: s.position, playing: s.playing,
          guide: s.beatGuide
        )
        .allowsHitTesting(false)
      }.overlay(alignment: .leading) {
        if let mark {
          let l = max(0, min(w, (mark - origin) * unit))
          let r = cursor
          Rectangle().fill(.orange.opacity(0.13)).frame(width: abs(l - r)).offset(x: min(l, r))
            .allowsHitTesting(false)
          Rectangle().fill(.orange).frame(width: 2).offset(x: l).allowsHitTesting(false)
        }
      }.overlay(alignment: .top) {
        VStack(spacing: 0) {
          RoundedRectangle(cornerRadius: 2).fill(lime).frame(width: 10, height: 8)
          Rectangle().fill(lime).frame(width: 1.5)
        }.offset(x: cursor - w / 2).allowsHitTesting(false)
      }
      .background(Color.white.opacity(0.018), in: .rect(cornerRadius: 10))
      .overlay(alignment: .top) {
        Color.clear.frame(height: 63).contentShape(Rectangle()).gesture(
          scrubGesture(window)
        )
        .onTapGesture(count: 2) {
          scale = 1
          windowStart = nil
        }.onTapGesture { loc in
          s.pause()
          windowStart = origin
          let raw = origin + loc.x / unit
          s.seek(s.nearestBeat(raw, tolerance: 8 / unit) ?? raw)
          s.followPlayhead()
        }
      }
      .overlay(alignment: .topLeading) {
        // On the line itself drag the playhead, not the sound underneath it.
        // Leave the envelope surface and selection taps available in their modes.
        if !selectMode && panelIndex != 1 {
          let nearTrim =
            s.active.map {
              abs($0.at - s.position) * unit < 20 || abs($0.end - s.position) * unit < 20
            } ?? false
          Color.clear.frame(width: 18).contentShape(Rectangle())
            .gesture(scrubGesture(window))
            .allowsHitTesting(scrubbing || !nearTrim)
            .padding(.top, 63)
            .offset(x: min(max(0, w - 18), max(0, cursor - 9)))
        }
      }
      .overlay {
        if panelIndex == 2 && s.snapBeats && !rhythm.isEmpty {
          BeatCutHandles(s: s, origin: origin, unit: unit, beats: rhythm)
        }
      }
      .onChange(of: scrubbing) { if !scrubbing { lastDrag = 0 } }
      .onChange(of: origin) {
        if windowStart != nil && windowStart != origin { windowStart = origin }
      }
      .coordinateSpace(name: "waveTracks")
      .background(
        TwoFingerScroll { dx in
          guard hud.isEmpty, pinch == nil, !scrubbing else { return }
          s.pause()
          if span >= s.p.duration {
            s.seek(window.scrub(from: s.position, pixels: dx))
          } else {
            let next = max(0, min(s.p.duration - span, origin - dx / unit))
            windowStart = next
            s.seek(s.position + next - origin)
          }
          s.followPlayhead()
        }
      )
      .simultaneousGesture(
        MagnifyGesture().onChanged { v in
          if !hud.isEmpty { return }
          if pinch == nil {
            pinch = scale
            windowStart = nil
          }
          scale = min(256, max(1, (pinch ?? 1) * v.magnification))
        }.onEnded { _ in pinch = nil })
    }
  }
}
