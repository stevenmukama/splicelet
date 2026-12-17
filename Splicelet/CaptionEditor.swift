import Speech
import SwiftUI

struct CaptionEditor: View {
  let s: Session
  @Environment(\.dismiss) var dismiss
  @State private var source: UUID?
  @AppStorage("captionLocale") private var language = "en_US"
  @State private var languages = [Locale]()
  @State private var loaded = false
  @State private var status = ""
  @State private var failureMessage = ""
  @State private var job: Task<Void, Never>?
  @State private var replace = false
  @State private var editing: Caption?
  @State private var correction = ""
  @State private var remove = false
  var body: some View {
    NavigationStack {
      ZStack {
        ink.ignoresSafeArea()
        VStack(spacing: 12) {
          if let cc = s.p.captions, !cc.lines.isEmpty {
            Preview(player: s.player).frame(height: 155).background(
              .black, in: .rect(cornerRadius: 14)
            ).clipped()
            HStack {
              Text(precise(s.position)).font(.caption.monospacedDigit())
              Button {
                s.toggle()
              } label: {
                Image(systemName: s.playing ? "pause.fill" : "play.fill").frame(
                  width: 32, height: 32)
              }.disabled(!s.ready)
              Slider(
                value: Binding(
                  get: { s.position },
                  set: {
                    s.pause()
                    s.seek($0)
                    s.followPlayhead()
                  }), in: 0...max(0.01, s.p.duration)
              ).accessibilityLabel("Caption preview")
            }
          } else {
            VStack(spacing: 12) {
              Image(systemName: "captions.bubble.fill").font(.system(size: 46)).foregroundStyle(
                lime)
              Text("Turn speech into captions").font(.title3.bold())
              Text(
                "Words appear in time with the audio. Review the transcript before exporting, especially for songs."
              ).multilineTextAlignment(.center).font(.subheadline).foregroundStyle(.secondary)
            }.padding(.vertical, 18)
          }
          ScrollView {
            VStack(spacing: 14) {
              if let cc = s.p.captions, !cc.lines.isEmpty {
                HStack {
                  Text("Transcript").font(.headline)
                  Spacer()
                  Text("\(cc.lines.count) lines").font(.caption).foregroundStyle(.secondary)
                  Menu {
                    Button("Generate again") { replace = true }
                    Button("Remove captions", role: .destructive) { remove = true }
                  } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 32, height: 32)
                  }
                }
                DisclosureGroup("Caption style") {
                  Toggle("Highlight current word", isOn: setting(\.highlight, true))
                  HStack {
                    Text("Size")
                    Slider(value: setting(\.scale, 1.0), in: 0.65...1.45)
                  }
                  HStack {
                    Text("Position")
                    Slider(value: setting(\.placement, 0.82), in: 0.1...0.9)
                  }
                }.font(.subheadline).padding(12).background(panel, in: .rect(cornerRadius: 14))
                LazyVStack(spacing: 6) {
                  ForEach(cc.lines) { line in
                    let active = s.position >= line.at && s.position < line.end
                    HStack(spacing: 10) {
                      Button {
                        s.pause()
                        s.seek(line.at)
                        s.followPlayhead()
                      } label: {
                        Text(precise(line.at)).font(
                          .system(size: 11, weight: .medium, design: .monospaced)
                        ).foregroundStyle(active ? lime : lilac)
                        Text(line.text).font(.subheadline).multilineTextAlignment(.leading)
                          .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading)
                      }
                      Button {
                        s.pause()
                        correction = line.text
                        editing = line
                      } label: {
                        Image(systemName: "pencil").frame(width: 30, height: 36)
                      }.accessibilityLabel("Correct caption")
                    }.padding(9).background(
                      active ? lime.opacity(0.12) : panel, in: .rect(cornerRadius: 12))
                  }
                }
                Text("Captions use project times. Regenerate after changing audio timing.").font(
                  .caption
                ).foregroundStyle(.secondary)
              }
              settings
            }.padding(.bottom, 20)
          }
        }.padding(.horizontal, 18).disabled(job != nil)
        if job != nil {
          Color.black.opacity(0.72).ignoresSafeArea()
          VStack(spacing: 16) {
            ProgressView()
            Text(status).font(.headline)
            Button("Cancel") {
              job?.cancel()
              status = "Cancelling…"
            }
          }.padding(24).background(.ultraThinMaterial, in: .rect(cornerRadius: 18))
        }
      }
      .navigationTitle("Auto captions").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button("Done") {
            s.pause()
            dismiss()
          }.disabled(job != nil)
        }
      }
      .task {
        if #available(iOS 26.0, *) {
          languages = await LocalSpeech.languages()
          if !languages.contains(where: { $0.identifier == language }) {
            language =
              languages.first(where: {
                $0.identifier.replacingOccurrences(of: "-", with: "_") == "en_US"
              })?.identifier ?? languages.first?.identifier ?? ""
          }
        }
        loaded = true
      }
      .onDisappear {
        job?.cancel()
        s.pause()
      }
      .alert(
        "Caption unavailable",
        isPresented: Binding(get: { !failureMessage.isEmpty }, set: { _ in failureMessage = "" })
      ) {
        Button("OK") {}
      } message: {
        Text(failureMessage)
      }
      .alert(
        "Edit caption",
        isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }),
        presenting: editing
      ) { line in
        TextField("Words", text: $correction)
        Button("Save") { change(line, correction) }
        Button("Delete line", role: .destructive) { change(line, "") }
        Button("Cancel", role: .cancel) {}
      }
      .confirmationDialog(
        "Replace existing captions?", isPresented: $replace, titleVisibility: .visible
      ) { Button("Regenerate") { generate() } }
      .confirmationDialog("Remove all captions?", isPresented: $remove, titleVisibility: .visible) {
        Button("Remove", role: .destructive) {
          var p = s.p
          p.captions = nil
          s.apply(p, s.index, jump: false)
        }
      }
    }.preferredColorScheme(.dark).tint(lime).interactiveDismissDisabled(job != nil)
  }
  var settings: some View {
    VStack(spacing: 14) {
      if #available(iOS 26.0, *) {
        VStack(spacing: 8) {
          HStack {
            Label("Audio", systemImage: "waveform")
            Spacer()
            Picker("Audio", selection: $source) {
              Text("Full mix").tag(nil as UUID?)
              ForEach(Array(s.lanes.enumerated()), id: \.element.id) { i, a in
                Text("\(i+1) · \(a.name)").tag(Optional(a.id))
              }
            }.labelsHidden()
          }
          Divider()
          HStack {
            Label("Language", systemImage: "globe")
            Spacer()
            if !loaded {
              ProgressView()
            } else if !languages.isEmpty {
              Picker("Language", selection: $language) {
                ForEach(languages, id: \.identifier) { locale in
                  Text(LocalSpeech.label(locale)).tag(locale.identifier)
                }
              }.labelsHidden()
            }
          }
        }.font(.subheadline).padding(15).background(panel, in: .rect(cornerRadius: 16))
        if loaded && languages.isEmpty {
          Text("No on-device languages available. Connect to Wi-Fi and reopen Captions.").font(
            .subheadline)
        }
        Button {
          if s.p.captions?.lines.isEmpty ?? true { generate() } else { replace = true }
        } label: {
          Label(
            s.p.captions == nil ? "Generate captions" : "Regenerate captions",
            systemImage: "captions.bubble"
          ).font(.headline).frame(maxWidth: .infinity, minHeight: 50).background(
            lime, in: Capsule()
          ).foregroundStyle(.black)
        }.disabled(languages.isEmpty || s.lanes.isEmpty).opacity(
          languages.isEmpty || s.lanes.isEmpty ? 0.5 : 1)
        if s.lanes.isEmpty { Text("Add audio or a video with speech first.").font(.subheadline) }
        Text(
          "Free • On-device recognition\nThe first use may download a language model from Apple. Choose a single voice track for clearer results."
        ).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
      } else {
        Text("Automatic captions require iOS 26 or later.")
      }
    }
  }
  func setting<T>(_ key: WritableKeyPath<Captions, T>, _ fallback: T) -> Binding<T> {
    Binding(
      get: { s.p.captions?[keyPath: key] ?? fallback },
      set: { v in
        var q = s.p
        q.captions?[keyPath: key] = v
        s.apply(q, s.index, jump: false, merge: true)
      })
  }
  func change(_ line: Caption, _ text: String) {
    var p = s.p
    guard let i = p.captions?.lines.firstIndex(where: { $0.id == line.id }) else { return }
    if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      p.captions?.lines.remove(at: i)
    } else {
      p.captions?.lines[i].replace(text)
    }
    if p.captions?.lines.isEmpty == true { p.captions = nil }
    s.apply(p, s.index, jump: false)
  }
  func generate() {
    guard #available(iOS 26.0, *), job == nil else { return }
    s.pause()
    status = "Preparing audio…"
    let track = s.lanes.first { $0.id == source }
    job = Task { @MainActor in
      defer { job = nil }
      do {
        let lines = try await LocalSpeech.generate(
          s.p, source: track, locale: Locale(identifier: language)
        ) { status = $0 }
        try Task.checkCancellation()
        var p = s.p
        var captions = p.captions ?? Captions(lines: [])
        captions.lines = lines
        p.captions = captions
        s.position = lines.first?.at ?? 0
        s.apply(p, s.index, jump: false)
        s.followPlayhead()
      } catch { if !Task.isCancelled { failureMessage = error.localizedDescription } }
    }
  }
}
