import AVFoundation
import SwiftUI

extension Caption {
  func timed(text: String, from lower: Double, to upper: Double, marks: [Double]) -> Caption {
    var result = self
    result.replace(text)
    let count = result.words.count
    guard count > 0 else { return result }
    let scale = (upper - lower) / max(0.00001, end - at)
    for i in result.words.indices {
      if marks.count == count {
        result.words[i].at = marks[i]
        result.words[i].end = i + 1 < count ? marks[i + 1] : upper
      } else if end > at {
        result.words[i].at = lower + (result.words[i].at - at) * scale
        result.words[i].end = lower + (result.words[i].end - at) * scale
      } else {
        result.words[i].at = lower + (upper - lower) * Double(i) / Double(count)
        result.words[i].end = lower + (upper - lower) * Double(i + 1) / Double(count)
      }
    }
    if marks.isEmpty { result.words[0].at = lower }
    result.words[count - 1].end = upper
    return result
  }
}

// Keep the original take across spelling corrections, including the temporary
// change in word count while replacing a word. Scale from the recorded bounds.
struct WordTake {
  let count: Int
  let start: Double
  let end: Double
  var taps = [Double]()

  func times(for words: Int, from lower: Double, to upper: Double) -> [Double] {
    guard count == words, taps.count == count, end > start, upper > lower else { return [] }
    if start == lower && end == upper { return taps }
    let scale = (upper - lower) / (end - start)
    return taps.map { lower + ($0 - start) * scale }
  }
}

struct CaptionTiming: View {
  let s: Session
  let line: Caption
  let lower: Double, upper: Double
  let existing: Bool
  @Environment(\.dismiss) private var dismiss
  @State private var text: String
  @State private var start: Double
  @State private var end: Double
  @State private var tapping = false
  @State private var take: WordTake?
  private var marks: [Double] { take?.taps ?? [] }
  @State private var confirmDelete = false
  @FocusState private var typing: Bool

  init(s: Session, line: Caption) {
    self.s = s
    self.line = line
    let lines = s.p.captions?.lines ?? []
    existing = lines.contains { $0.id == line.id }
    let rest = lines.filter { $0.id != line.id }
    lower = rest.last(where: { $0.at < line.at })?.end ?? 0
    upper = min(s.p.duration, rest.first(where: { $0.at >= line.at })?.at ?? s.p.duration)
    _text = State(initialValue: line.text)
    _start = State(initialValue: line.at)
    _end = State(initialValue: min(s.p.duration, line.end))
  }
  private var words: [String] { text.split(whereSeparator: { $0.isWhitespace }).map(String.init) }
  private var valid: Bool {
    !words.isEmpty && start >= lower && end <= upper && end - start >= 0.04
      && (marks.isEmpty || marks.count == take?.count)
  }
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 20) {
          TextField("Type a caption or lyric", text: $text, axis: .vertical)
            .lineLimit(2...5).font(.title3.weight(.semibold)).padding(16)
            .background(panel, in: .rect(cornerRadius: 16)).focused($typing)
            .disabled(tapping)
          VStack(spacing: 16) {
            boundary("Start", $start, lower, end - 0.04)
            boundary("End", $end, start + 0.04, upper)
          }.padding().background(panel, in: .rect(cornerRadius: 16)).disabled(tapping)
          if words.count != (take?.count ?? line.words.count) && (existing || take != nil) {
            Text("Changing the word count spaces the words evenly unless you tap their timing.")
              .font(.caption).foregroundStyle(.secondary)
          }
          HStack {
            Button {
              typing = false
              if s.playing {
                s.pause()
                tapping = false
              } else {
                play()
              }
            } label: {
              Label(
                s.playing ? "Stop" : "Listen", systemImage: s.playing ? "stop.fill" : "play.fill")
            }
            Spacer()
            Text(precise(s.position)).font(.callout.monospacedDigit())
          }.disabled(!s.ready || end <= start)
          if !words.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
              Text("Sync to the song").font(.headline)
              Text(
                "Start playback, then tap as each word begins. The last word stays until the line ends."
              ).font(.subheadline).foregroundStyle(.secondary)
              if tapping && marks.count < words.count {
                Button {
                  let now = s.player.currentTime().seconds
                  guard now.isFinite, now >= start, now < end,
                    now >= (marks.last.map { $0 + 0.02 } ?? start)
                  else { return }
                  guard tapping, marks.count < words.count else { return }
                  take?.taps.append(now)
                  if marks.count == words.count {
                    tapping = false
                    s.pause()
                  }
                } label: {
                  Text(words[marks.count]).font(.title2.bold()).lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, minHeight: 64).background(
                      lime, in: .rect(cornerRadius: 16)
                    ).foregroundStyle(.black)
                }.disabled(!s.playing)
              } else {
                Button(marks.isEmpty ? "Start tap sync" : "Record timing again") {
                  typing = false
                  take = WordTake(count: words.count, start: start, end: end)
                  tapping = true
                  play()
                }.disabled(!s.ready || end <= start)
              }
              if tapping || !marks.isEmpty {
                HStack {
                  Text("\(marks.count) / \(take?.count ?? words.count) words").font(
                    .caption.monospacedDigit())
                  Spacer()
                  Button("Clear taps") {
                    s.pause()
                    take = nil
                    tapping = false
                  }
                }
              }
            }.padding().background(panel, in: .rect(cornerRadius: 16))
          }
          if existing { Button("Delete line", role: .destructive) { confirmDelete = true } }
        }.padding()
      }.scrollDismissesKeyboard(.interactively)
        .navigationTitle(existing ? "Edit caption" : "New caption").navigationBarTitleDisplayMode(
          .inline
        )
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
          ToolbarItem(placement: .confirmationAction) {
            Button("Save") { commit(delete: false) }.disabled(!valid || tapping)
          }
        }
        .confirmationDialog("Delete this caption?", isPresented: $confirmDelete) {
          Button("Delete line", role: .destructive) { commit(delete: true) }
        }
    }.preferredColorScheme(.dark).tint(lime)
      .onChange(of: s.playing) { if !s.playing { tapping = false } }
      .onDisappear { s.pause() }
  }
  private func boundary(_ name: String, _ value: Binding<Double>, _ low: Double, _ high: Double)
    -> some View
  {
    VStack(spacing: 4) {
      HStack {
        Text(name)
        Spacer()
        Button {
          value.wrappedValue = max(low, value.wrappedValue - 0.05)
        } label: {
          Image(systemName: "minus.circle").frame(width: 32, height: 32)
        }
        Text(precise(value.wrappedValue)).monospacedDigit()
        Button {
          value.wrappedValue = min(high, value.wrappedValue + 0.05)
        } label: {
          Image(systemName: "plus.circle").frame(width: 32, height: 32)
        }
      }
      Slider(value: value, in: low...max(low + 0.0001, high)).accessibilityLabel(name)
    }.disabled(high <= low).onChange(of: value.wrappedValue) {
      s.pause()
      s.seek(value.wrappedValue)
      s.followPlayhead()
    }
  }
  private func play() {
    s.pause()
    s.seek(max(0, start - 0.65))
    s.previewStop = end
    s.player.play()
    s.playing = true
  }
  private func commit(delete: Bool) {
    s.pause()
    var project = s.p
    var cc = project.captions ?? Captions(lines: [])
    cc.lines.removeAll { $0.id == line.id }
    if !delete {
      let times = take?.times(for: words.count, from: start, to: end) ?? []
      let replacement = line.timed(text: text, from: start, to: end, marks: times)
      cc.lines.append(replacement)
      cc.lines.sort { $0.at < $1.at }
      s.seek(replacement.at)
      s.followPlayhead()
    }
    project.captions = cc.lines.isEmpty ? nil : cc
    s.apply(project, s.index, jump: false)
    dismiss()
  }
}
