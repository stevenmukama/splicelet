import AVFoundation
import Photos
import PhotosUI
import SwiftUI

final class Screen: UIView {
  override class var layerClass: AnyClass { AVPlayerLayer.self }
}
struct Preview: UIViewRepresentable {
  let player: AVPlayer
  func makeUIView(context: Context) -> Screen {
    let view = Screen()
    (view.layer as? AVPlayerLayer)?.player = player
    return view
  }
  func updateUIView(_ uiView: Screen, context: Context) {}
}
enum Tool: String, CaseIterable {
  case edit = "Edit"
  case sound = "Audio"
  case captions = "Captions"
  case trim = "Trim"
  case canvas = "Canvas"
  case text = "Text"
  case look = "Look"
  case speed = "Speed"
  case fade = "Fade"
  var icon: String {
    switch self {
    case .edit: "scissors"
    case .captions: "captions.bubble"
    case .trim: "timeline.selection"
    case .canvas: "crop"
    case .text: "textformat"
    case .look: "camera.filters"
    case .speed: "speedometer"
    case .sound: "waveform"
    case .fade: "square.on.square"
    }
  }
}
struct Editor: View {
  @Environment(\.dismiss) var dismiss
  @State var s: Session
  @State var tool = Tool.edit
  @State var firstOpen = true
  @Environment(\.scenePhase) var scenePhase
  @State var items = [PhotosPickerItem]()
  @State var music = false
  @State private var pendingVideo: NSItemProvider?
  @State var expandedAudio = false
  @State var titleOrigin: CGPoint?
  @State var exporting = false
  @State var result: URL?
  @State var rename = false
  @State var name = ""
  @State var saved = false
  let clock = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
  init(project: Project) { _s = State(initialValue: Session(project)) }
  var body: some View {
    ZStack {
      ink.ignoresSafeArea()
      VStack(spacing: 10) {
        header
        if tool != .sound || !expandedAudio {
          Preview(player: s.player).background(.black).clipShape(.rect(cornerRadius: 14))
            .onTapGesture { if s.ready { s.toggle() } }
            .simultaneousGesture(
              DragGesture(minimumDistance: 5, coordinateSpace: .local).onChanged { value in
                guard tool == .text, !s.clip.title.isEmpty else { return }
                let origin = titleOrigin ?? CGPoint(x: s.clip.tx, y: s.clip.ty)
                titleOrigin = origin
                var q = s.p
                q.clips[s.index].tx = min(0.95, max(0.05, origin.x + value.translation.width / 240))
                q.clips[s.index].ty = min(
                  0.95, max(0.05, origin.y + value.translation.height / 310))
                s.apply(q, s.index, jump: false, merge: true)
              }.onEnded { _ in titleOrigin = nil })
        }
        if tool == .sound {
          Mixer(s: s, importing: $music, expanded: $expandedAudio) {
            s.pause()
            expandedAudio = false
            tool = .edit
          }
        } else {
          playback
          timeline
          tools
          ScrollView { controls.padding(.horizontal, 12).padding(.vertical, 10) }
            .frame(height: tool == .sound || tool == .text || tool == .look ? 183 : 145).background(
              panel, in: .rect(cornerRadius: 18)
            ).id(tool)
        }
      }.padding(.horizontal, 14).disabled(!s.busy.isEmpty || s.recorder != nil)
      if s.recorder != nil {
        VStack {
          Spacer()
          VStack(spacing: 15) {
            Label("Recording voiceover", systemImage: "mic.fill").foregroundStyle(.pink).font(
              .headline)
            Text(stamp(max(0, s.position - s.recordingStart))).monospacedDigit()
            HStack {
              Button("Discard") { s.endVoiceover(discard: true) }.buttonStyle(.bordered)
              Button("Stop & save") { s.endVoiceover() }.buttonStyle(.borderedProminent)
                .foregroundStyle(.black)
            }
          }.padding(24).frame(maxWidth: .infinity).background(
            .ultraThickMaterial, in: .rect(cornerRadius: 22))
        }.padding()
      }
      if !s.audioNotice.isEmpty {
        VStack {
          Label(s.audioNotice, systemImage: "checkmark.circle.fill").font(.caption.bold())
            .foregroundStyle(lime).padding(12).background(.ultraThinMaterial, in: Capsule())
            .padding(.top, 55)
          Spacer()
        }.allowsHitTesting(false).task(id: s.audioNotice) {
          do {
            try await Task.sleep(for: .seconds(3))
            s.audioNotice = ""
          } catch {}
        }
      }
      if !s.busy.isEmpty {
        Color.black.opacity(0.65).ignoresSafeArea()
        ProgressView(s.busy).padding(24).background(.regularMaterial, in: .rect(cornerRadius: 20))
      }
    }
    .onAppear {
      try? AVAudioSession.sharedInstance().setCategory(.playback)
      #if DEBUG
        if CommandLine.arguments.contains("-captionTest") { s.showCaptions = true }
        if CommandLine.arguments.contains("-mixUI") { tool = .sound }
        if CommandLine.arguments.contains("-precision") { s.position = 1.85 }
      #endif
      s.prepare()
      Task { await s.upgradeMusic() }
    }
    .task(id: s.p.clips.map(\.file)) {
      await s.discoverAudio()
      if !Task.isCancelled && firstOpen {
        firstOpen = false
        if tool == .edit && !s.lanes.isEmpty { tool = .sound }
      }
    }
    .sheet(isPresented: Binding(get: { s.showCaptions }, set: { s.showCaptions = $0 })) {
      CaptionEditor(s: s)
    }
    .onChange(of: tool) {
      if tool != .sound {
        s.pause()
        if s.soloID != nil {
          s.soloID = nil
          s.prepare()
        }
      }
    }
    .onChange(of: scenePhase) { if scenePhase == .background { s.endVoiceover() } }
    .onDisappear {
      s.pause()
      s.rebuild?.cancel()
      if let disk = try? JSONDecoder().decode(Project.self, from: Data(contentsOf: s.p.json)),
        disk == s.p
      {
        let keep = Set(
          disk.clips.map(\.file) + disk.sounds.map(\.file) + [disk.music ?? "", "edit.json"])
        for file in (try? files.contentsOfDirectory(atPath: disk.folder.path)) ?? []
        where !keep.contains(file)
          && UUID(uuidString: (file as NSString).deletingPathExtension) != nil
        {
          try? files.removeItem(at: disk.folder.appendingPathComponent(file))
        }
      }
    }
    .onReceive(clock) { _ in
      s.tick()
      if let input = s.recorder, !s.playing || !input.isRecording { s.endVoiceover() }
    }
    .onChange(of: items) { addClips() }
    .sheet(
      isPresented: Binding(get: { s.pickAudioVideo }, set: { s.pickAudioVideo = $0 }),
      onDismiss: {
        guard let provider = pendingVideo else { return }
        pendingVideo = nil
        Task { do { try await s.extract(provider) } catch { s.error = error.localizedDescription } }
      }
    ) {
      AudioVideoPicker { provider in
        pendingVideo = provider
        s.pickAudioVideo = false
      }.ignoresSafeArea()
    }
    .fileImporter(
      isPresented: $music, allowedContentTypes: [.audio, .movie], allowsMultipleSelection: true
    ) { r in
      Task {
        do { try await s.addSounds(r.get()) } catch let error as CocoaError
          where error.code == .userCancelled
        { return } catch { s.error = error.localizedDescription }
      }
    }
    .confirmationDialog("Export MP4 at 30 fps", isPresented: $exporting, titleVisibility: .visible)
    {
      Button("1080p · Full HD") { export(1080) }
      Button("720p · Smaller file") { export(720) }
    }
    .sheet(isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
      if let url = result {
        VStack(spacing: 22) {
          Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(lime)
          Text("Video ready").font(.title.bold())
          Button(saved ? "Saved to Photos" : "Save to Photos") {
            Task {
              do {
                try await PHPhotoLibrary.shared().performChanges {
                  PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
                }
                saved = true
              } catch {
                result = nil
                s.error = error.localizedDescription
              }
            }
          }.buttonStyle(.borderedProminent).foregroundStyle(.black).disabled(saved)
          ShareLink(item: url) {
            Label("Share or save to Files", systemImage: "square.and.arrow.up")
          }
        }.presentationDetents([.medium]).preferredColorScheme(.dark)
      }
    }
    .alert("Project name", isPresented: $rename) {
      TextField("Name", text: $name)
      Button("Save") {
        var p = s.p
        p.name = name.isEmpty ? "Untitled" : name
        s.apply(p, s.index, jump: false)
      }
      Button("Cancel", role: .cancel) {}
    }
    .alert("Splicelet", isPresented: Binding(get: { !s.error.isEmpty }, set: { _ in s.error = "" }))
    {
      Button("OK") {}
    } message: {
      Text(s.error)
    }
  }
  func export(_ n: Double) {
    s.pause()
    s.busy = "Exporting \(Int(n))p…"
    saved = false
    Task {
      defer { s.busy = "" }
      do { result = try await Media.export(s.p, n) } catch { s.error = error.localizedDescription }
    }
  }
  func addClips() {
    guard !items.isEmpty else { return }
    s.pause()
    s.busy = "Adding clips…"
    Task {
      defer {
        s.busy = ""
        items = []
      }
      do {
        let q = try await Media.load(items, into: s.p)
        s.apply(q, s.p.clips.count)
      } catch { s.error = error.localizedDescription }
    }
  }
  var header: some View {
    HStack(spacing: 14) {
      Button {
        dismiss()
      } label: {
        Image(systemName: "chevron.left").frame(width: 30, height: 42)
      }
      Button {
        name = s.p.name
        rename = true
      } label: {
        Text(s.p.name).lineLimit(1).font(.headline)
      }
      Spacer()
      Button {
        s.undo()
      } label: {
        Image(systemName: "arrow.uturn.backward")
      }.disabled(s.past.isEmpty)
      Button {
        s.redo()
      } label: {
        Image(systemName: "arrow.uturn.forward")
      }.disabled(s.future.isEmpty)
      Button {
        s.pause()
        exporting = true
      } label: {
        Text("Export").font(.subheadline.bold()).padding(.horizontal, 16).padding(.vertical, 10)
          .foregroundStyle(.black).background(lime, in: Capsule())
      }
    }.tint(.white)
  }
  var playback: some View {
    VStack(spacing: 2) {
      HStack {
        Text(stamp(s.position)).foregroundStyle(lime)
        Spacer()
        Button {
          s.toggle()
        } label: {
          Image(systemName: s.playing ? "pause.fill" : "play.fill").font(.title3).frame(
            width: 50, height: 34)
        }.disabled(!s.ready).tint(.white)
        Spacer()
        Text(stamp(s.p.duration)).foregroundStyle(.secondary)
      }.font(.caption.monospacedDigit())
      Slider(
        value: Binding(
          get: { s.position },
          set: {
            s.pause()
            s.seek($0)
            s.followPlayhead()
          }), in: 0...max(0.01, s.p.duration)
      ).accessibilityLabel("Playhead")
    }
  }
  var timeline: some View {
    HStack {
      ScrollViewReader { proxy in
        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 5) {
            ForEach(Array(s.p.clips.enumerated()), id: \.element.id) { i, c in
              Button {
                s.select(i)
              } label: {
                Thumb(project: s.p, clip: c).frame(
                  width: max(72, min(170, c.duration * 24)), height: 58
                )
                .overlay(alignment: .bottomLeading) {
                  Text(String(format: "%.1fs", c.duration)).font(.caption2.bold()).padding(4)
                    .background(.black.opacity(0.62), in: .capsule).padding(4)
                }
                .overlay(alignment: .topTrailing) {
                  if !c.title.isEmpty {
                    Image(systemName: "textformat").font(.caption2).padding(4).background(
                      .black.opacity(0.7), in: Circle()
                    ).padding(4)
                  }
                }
                .clipShape(.rect(cornerRadius: 10)).overlay(
                  RoundedRectangle(cornerRadius: 10).strokeBorder(
                    i == s.index ? lime : .clear, lineWidth: 3))
              }.buttonStyle(.plain).id(c.id)
            }
          }
        }.onChange(of: s.index) { withAnimation { proxy.scrollTo(s.clip.id, anchor: .center) } }
      }
      PhotosPicker(
        selection: $items, selectionBehavior: .ordered, matching: .any(of: [.videos, .images]),
        preferredItemEncoding: .current
      ) {
        Image(systemName: "plus").frame(width: 42, height: 58).background(
          panel, in: .rect(cornerRadius: 12))
      }
    }.frame(height: 60)
  }
  var tools: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 5) {
        ForEach(Tool.allCases, id: \.self) { t in
          Button {
            if t == .captions {
              s.pause()
              s.showCaptions = true
            } else {
              tool = t
            }
          } label: {
            VStack(spacing: 6) {
              Image(systemName: t.icon).font(.system(size: 18)).frame(height: 22)
              Text(t.rawValue).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(t == tool ? lime : .white).frame(width: 54, height: 55).background(
              t == tool ? lime.opacity(0.1) : .clear, in: .rect(cornerRadius: 12))
          }
        }
      }
    }
  }
}
