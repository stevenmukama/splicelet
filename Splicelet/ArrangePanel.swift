import AVKit
import SwiftUI
import UniformTypeIdentifiers

struct AudioLayout: Codable {
  var hidden = Set<UUID>()
  var collapsed = Set<UUID>()
  var order = [UUID]()
  var zoom = 1.0, playhead = 0.0
  var fit = false
}

struct AudioProposal: Identifiable {
  let id = UUID()
  let title: String
  let original: Project
  let project: Project
  let start: Double
  var staged: URL?
}

struct ArrangePanel: View {
  let s: Session
  @Binding var layout: AudioLayout
  @Binding var selecting: Bool
  @State private var tools = false
  @State private var preview: AudioProposal?
  @State private var gain = 0.75
  @State private var start = ""
  @State private var count = 2
  @State private var fill = true
  @State private var fade = false
  @State private var hue = 0.44
  @State private var replacing = false
  @State private var loading = false
  @State private var message = ""
  @State private var rename: AudioGroup?
  @State private var name = ""
  private var clips: [Sound] { s.selectedAudio.sorted { $0.at < $1.at } }

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Label("\(s.selectedSounds.count) selected", systemImage: "checkmark.circle.fill")
          .foregroundStyle(lime)
        Spacer()
        Button("All") { s.selectedSounds = Set(s.lanes.map(\.id)) }
        Button("Clear") { s.selectedSounds.removeAll() }
        Button("Done") {
          selecting = false
          s.selectedSounds.removeAll()
        }.foregroundStyle(lime)
      }.font(.subheadline.bold())
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          tile("Arrange", "slider.horizontal.3") { tools = true }
          Group {
            tile("Copy", "doc.on.doc") {
              s.clipboard = clips.first
              s.extraCopies = Array(clips.dropFirst())
              message = "Copied. Move the playhead and tap Paste."
            }
            tile("Duplicate", "plus.square.on.square") { propose(.duplicate, "Duplicate") }
            tile("Group", "square.stack.3d.up") { run(.group) }.disabled(clips.count < 2)
            tile(clips.allSatisfy(\.muted) ? "Unmute" : "Mute", "speaker.slash") {
              run(.mute(!clips.allSatisfy(\.muted)))
            }
            tile("Delete", "trash", .red) {
              propose(.delete, s.p.rippleAudio == true ? "Ripple delete" : "Delete audio")
            }
          }.disabled(clips.isEmpty)
          tile("Paste", "doc.on.clipboard") { s.pasteSound() }.disabled(s.clipboard == nil)
        }
      }
      Text(message.isEmpty ? "Tap clips to select. Drag a selection to move it together." : message)
        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
    }.padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
      .onChange(of: s.selectedSounds, initial: true) { reset() }
      .sheet(isPresented: $tools) { inspector.sheet(item: $preview) { review($0) } }
      .sheet(item: Binding(get: { tools ? nil : preview }, set: { preview = $0 })) { review($0) }
  }

  func tile(_ title: String, _ icon: String, _ accent: Color = lime, _ tap: @escaping () -> Void)
    -> some View
  {
    Button(action: tap) {
      VStack(spacing: 7) {
        Image(systemName: icon).font(.title3).foregroundStyle(accent)
        Text(title).font(.caption.bold())
      }.frame(width: 78, height: 66).background(
        .white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
    }.buttonStyle(.plain)
  }

  private func review(_ proposal: AudioProposal) -> some View {
    AudioReview(s: s, proposal: proposal) { reset() }
  }
  private func reset() {
    gain = clips.first?.volume ?? 0.75
    start = String(format: "%.3f", clips.first?.at ?? 0)
    message = ""
  }
  private func run(_ operation: Arrangement) {
    do {
      s.apply(try s.arrange(operation, clips), s.index, jump: false)
      reset()
    } catch { message = error.localizedDescription }
  }
  private func propose(_ operation: Arrangement, _ title: String, staged: URL? = nil) {
    s.pause()
    do {
      let q = try s.arrange(operation, clips)
      let old = Dictionary(uniqueKeysWithValues: s.p.sounds.map { ($0.id, $0) })
      let first = q.sounds.filter { old[$0.id] != $0 }.map(\.at).min() ?? clips.first?.at ?? 0
      preview = AudioProposal(
        title: title, original: s.p, project: q,
        start: max(0, min(first, clips.first?.at ?? first) - 0.4), staged: staged)
    } catch {
      if let staged { try? files.removeItem(at: staged) }
      message = error.localizedDescription
    }
  }

  private var inspector: some View {
    NavigationStack {
      List {
        Section {
          Toggle(
            "Ripple delete",
            isOn: Binding(
              get: { s.p.rippleAudio == true },
              set: { flag in
                var q = s.p
                q.rippleAudio = flag
                s.apply(q, s.index, jump: false)
              }))
        } footer: {
          Text(
            "Moves later independent audio left after a deletion. Linked video sound stays in sync."
          )
        }
        if !clips.isEmpty {
          timing
          mix
          if clips.count == 1 { repetition }
        }
        library
      }.navigationTitle("Arrange · \(clips.count)").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done") { tools = false }.disabled(loading) }
        .safeAreaInset(edge: .bottom) {
          if !message.isEmpty {
            Text(message).font(.callout).padding().background(
              .thickMaterial, in: RoundedRectangle(cornerRadius: 15))
          }
        }
    }.preferredColorScheme(.dark).tint(lime).interactiveDismissDisabled(loading)
      .alert(
        "Rename group",
        isPresented: Binding(get: { rename != nil }, set: { if !$0 { rename = nil } })
      ) {
        TextField("Group name", text: $name)
        Button("Save") { if let g = rename { change(g) { $0.name = name } } }.disabled(
          name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        Button("Cancel", role: .cancel) {}
      }
      .fileImporter(isPresented: $replacing, allowedContentTypes: [.audio, .movie]) { result in
        guard let a = clips.first else { return }
        loading = true
        Task {
          defer { loading = false }
          do {
            let file = try result.get()
            let next = try await AudioFiles.stage(
              file, folder: s.p.folder, video: false, at: a.at, limit: s.p.duration)
            propose(
              .replace(next), "Replace with " + next.name,
              staged: s.p.folder.appendingPathComponent(next.file))
          } catch { message = error.localizedDescription }
        }
      }.disabled(loading).overlay {
        if loading { ProgressView("Preparing replacement…").padding().background(.regularMaterial) }
      }
  }
  private var timing: some View {
    Section("Timing") {
      HStack {
        Text("Start (s)")
        TextField("Seconds", text: $start).keyboardType(.decimalPad).monospacedDigit()
          .multilineTextAlignment(.trailing)
        Button("Move") {
          guard let t = Double(start.replacingOccurrences(of: ",", with: ".")), t.isFinite else {
            message = "Enter seconds, for example 1.250."
            return
          }
          propose(.move(t - (clips.first?.at ?? 0)), "Move selection")
        }.buttonStyle(.borderless)
      }
      HStack {
        ForEach([-100, -10, -1, 1, 10, 100], id: \.self) { ms in
          Button(ms > 0 ? "+\(ms)" : "\(ms)") { run(.move(Double(ms) / 1000)) }.frame(
            maxWidth: .infinity)
        }
        Text("ms").foregroundStyle(.secondary)
      }.buttonStyle(.borderless).font(.caption.bold().monospacedDigit())
      if clips.count > 1 {
        Menu("Align & space") {
          Button("Align starts") { propose(.alignStart, "Align starts") }
          Button("Align ends") { propose(.alignEnd, "Align ends") }
          Button("Distribute evenly") { propose(.distribute, "Distribute") }
          Button("Close first gap") { propose(.closeGaps(firstOnly: true), "Close first gap") }
          Button("Close all selected gaps") { propose(.closeGaps(firstOnly: false), "Close gaps") }
        }
      }
    }
  }
  private var mix: some View {
    Section("Selection") {
      HStack {
        Slider(value: $gain, in: 0...1)
        Button("Set \(Int(gain*100))%") { run(.volume(gain)) }.buttonStyle(.borderless)
          .monospacedDigit()
      }
      lock("Lock clips", \.locked)
      lock("Lock position", \.positionLocked)
      lock("Lock volume", \.volumeLocked)
      HStack {
        Slider(value: $hue, in: 0...1).tint(Color(hue: hue, saturation: 0.7, brightness: 1))
        Button("Set color") { run(.color(hue)) }
        Button("Reset") { run(.color(nil)) }
      }.buttonStyle(.borderless)
      if clips.contains(where: { $0.groupID != nil }) {
        Button("Remove selection from group") { run(.ungroup) }
      }
      if clips.count == 1 { Button("Replace audio from Files") { replacing = true } }
    }
  }
  private func lock(_ title: String, _ key: WritableKeyPath<Sound, Bool?>) -> some View {
    Toggle(
      title,
      isOn: Binding(
        get: { clips.allSatisfy { $0[keyPath: key] == true } }, set: { run(.lock(key, $0)) }))
  }
  private var repetition: some View {
    Section("Repeat") {
      Toggle("Fill to video end", isOn: $fill)
      if !fill { Stepper("\(count) extra copies", value: $count, in: 1...64) }
      Toggle("Crossfade · up to 250 ms", isOn: $fade)
      Button("Preview repeat") {
        propose(.loop(fill ? nil : count, fade ? 0.25 : 0), "Repeat audio")
      }
    }
  }
  private func change(_ group: AudioGroup, _ update: (inout AudioGroup) -> Void) {
    var q = s.p
    guard var list = q.audioGroups, let i = list.firstIndex(where: { $0.id == group.id }) else {
      return
    }
    update(&list[i])
    q.audioGroups = list
    s.apply(q, s.index, jump: false)
  }
  @ViewBuilder private var library: some View {
    if let groups = s.p.audioGroups, !groups.isEmpty {
      Section("Groups") {
        ForEach(groups) { group in
          HStack {
            Button(group.name) {
              s.selectedSounds = Set(s.lanes.filter { $0.groupID == group.id }.map(\.id))
            }
            Spacer()
            Button {
              name = group.name
              rename = group
            } label: {
              Image(systemName: "pencil")
            }
            Button {
              change(group) { $0.locked.toggle() }
            } label: {
              Image(systemName: group.locked ? "lock.fill" : "lock.open")
            }
            Button {
              change(group) { $0.muted.toggle() }
            } label: {
              Image(systemName: group.muted ? "speaker.slash.fill" : "speaker.wave.2")
            }
            Button {
              toggle(group.id, in: &layout.collapsed)
            } label: {
              Image(
                systemName: layout.collapsed.contains(group.id) ? "chevron.right" : "chevron.down")
            }
          }.buttonStyle(.borderless)
        }
      }
    }
    Section("Tracks · visibility only affects the timeline") {
      ForEach(s.lanes) { a in
        HStack {
          Button {
            s.toggleSelection(a)
          } label: {
            Label(
              a.name,
              systemImage: s.selectedSounds.contains(a.id) ? "checkmark.circle.fill" : "circle")
          }
          Spacer()
          Button {
            toggle(a.id, in: &layout.hidden)
          } label: {
            Image(systemName: layout.hidden.contains(a.id) ? "eye.slash" : "eye")
          }
        }.buttonStyle(.borderless)
      }
    }
  }
  private func toggle(_ id: UUID, in set: inout Set<UUID>) {
    if !set.insert(id).inserted { set.remove(id) }
  }
}

struct AudioReview: View {
  let s: Session
  let proposal: AudioProposal
  let applied: () -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var player = AVPlayer()
  @State private var ready = false
  @State private var saved = false
  @State private var before = false
  @State private var issue = ""
  var body: some View {
    NavigationStack {
      VStack(spacing: 18) {
        Picker("Compare", selection: $before) {
          Text("Before").tag(true)
          Text("After").tag(false)
        }.pickerStyle(.segmented).disabled(!ready && issue.isEmpty)
        VideoPlayer(player: player).overlay { if !ready && issue.isEmpty { ProgressView() } }
        Text(issue.isEmpty ? "Preview only · Apply saves one undoable edit" : issue).font(.callout)
        Button("Apply changes") {
          do {
            try s.applySync(proposal.project, original: proposal.original)
            saved = true
            applied()
            dismiss()
          } catch { issue = error.localizedDescription }
        }.buttonStyle(.borderedProminent).tint(lime).foregroundStyle(.black).disabled(
          !ready || before)
      }.padding().navigationTitle(proposal.title).navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Cancel") { dismiss() } }
    }.preferredColorScheme(.dark)
      .task(id: before) {
        player.pause()
        ready = false
        issue = ""
        do {
          let edit = try await Edit.make(before ? proposal.original : proposal.project, 540)
          try Task.checkCancellation()
          player.replaceCurrentItem(with: edit.item())
          await player.seek(to: time(proposal.start))
          try Task.checkCancellation()
          ready = true
          player.play()
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
      }.onDisappear {
        player.pause()
        if !saved, let url = proposal.staged { try? files.removeItem(at: url) }
      }
  }
}
