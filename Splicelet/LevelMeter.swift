import AVFoundation
import SwiftUI

struct LevelMeter: View {
  let s: Session
  @State private var frames = [MixFrame]()
  @State private var origin = 0.0
  @State private var unavailable = false
  @State private var expanded = false
  private var frame: MixFrame {
    let i = Int(floor((s.position - origin) * 20))
    guard s.ready, s.playing, !s.player.isMuted, i >= 0, frames.indices.contains(i) else {
      return MixFrame()
    }
    return frames[i]
  }
  private func db(_ v: Double) -> Double { 20 * log10(max(v, 0.001)) }
  var body: some View {
    let f = frame
    Button {
      withAnimation(.easeOut(duration: 0.16)) { expanded.toggle() }
    } label: {
      HStack(spacing: 8) {
        Image(systemName: "waveform").foregroundStyle(f.peak >= 0.99 ? Color.red : lime)
        VStack(spacing: 3) {
          strip(f.left)
          strip(f.right)
        }
        if expanded || unavailable || f.peak >= 0.99 {
          Text(
            unavailable
              ? "—"
              : f.peak >= 0.99
                ? "PEAK" : f.peak > 0.001 ? String(format: "%.1f dB", db(f.peak)) : "−∞ dB"
          )
          .font(.caption2.bold().monospacedDigit()).foregroundStyle(
            f.peak >= 0.99 ? Color.red : .white)
        }
      }.frame(height: 22)
    }.buttonStyle(.plain).accessibilityLabel("Stereo mix level")
      .accessibilityValue(unavailable ? "Unavailable" : "\(Int(db(f.peak))) decibels")
      .task(id: s.ready && s.playing) {
        frames = []
        unavailable = false
        guard s.ready, s.playing, let item = s.player.currentItem else { return }
        // Decode short windows of the same composition and mix as preview, off the UI thread.
        do {
          while !Task.isCancelled {
            let pos = s.position
            let end = origin + Double(frames.count) / 20
            if frames.isEmpty || pos < origin || (pos > end - 1 && end < s.p.duration - 0.001) {
              let from = max(0, pos - 0.1)
              let range = CMTimeRange(start: time(from), end: time(min(s.p.duration, from + 4)))
              let block = try await MixFrame.read(item.asset, mix: item.audioMix, range: range)
              try Task.checkCancellation()
              guard !block.isEmpty else { return }
              frames = block
              origin = range.start.seconds
            }
            try await Task.sleep(for: .milliseconds(160))
          }
        } catch { if !Task.isCancelled { unavailable = true } }
      }
  }
  private func strip(_ v: Double) -> some View {
    let progress = max(0, min(1, (db(v) + 48) / 48))
    return Canvas { ctx, size in
      let step = size.width / 36
      for i in 0..<36 {
        let color: Color = i >= 34 ? .red : i >= 29 ? .orange : lime
        let rect = CGRect(x: Double(i) * step, y: 0, width: max(1, step - 1.5), height: size.height)
        ctx.fill(
          Path(roundedRect: rect, cornerRadius: 1),
          with: .color(color.opacity(Double(i) < progress * 36 ? 1 : 0.16)))
      }
    }.frame(height: 4)
  }
}
