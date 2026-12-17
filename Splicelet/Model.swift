import AVFoundation
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

let files = FileManager.default
let root = URL.documentsDirectory
let lime = Color(red: 0.78, green: 1, blue: 0.4)
let lilac = Color(red: 0.72, green: 0.63, blue: 1)
let ink = Color(red: 0.065, green: 0.065, blue: 0.085)
let panel = Color.white.opacity(0.075)
func time(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: 600) }
func stamp(_ s: Double) -> String {
  String(format: "%02d:%02d.%d", Int(s) / 60, Int(s) % 60, Int(s * 10) % 10)
}
func failure(_ message: String) -> NSError {
  NSError(domain: "Splicelet", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}
struct Movie: Transferable {
  let url: URL
  static var transferRepresentation: some TransferRepresentation {
    FileRepresentation(importedContentType: .movie) { item in
      let u = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        .appendingPathExtension(item.file.pathExtension)
      try files.copyItem(at: item.file, to: u)
      return Movie(url: u)
    }
  }
}
enum CanvasSize: String, Codable, CaseIterable {
  case vertical = "9:16"
  case square = "1:1"
  case wide = "16:9"
  case portrait = "4:5"
  func size(_ n: Double) -> CGSize {
    switch self {
    case .vertical: return .init(width: n, height: n * 16 / 9)
    case .wide: return .init(width: n * 16 / 9, height: n)
    case .square: return .init(width: n, height: n)
    case .portrait: return .init(width: n, height: n * 1.25)
    }
  }
}
struct Clip: Codable, Identifiable, Equatable {
  var id = UUID()
  var file: String, length: Double, end: Double
  var minimum = 0.0, start = 0.0, rate = 1.0, volume = 1.0, light = 0.0, contrast = 1.0
  var fill = false, zoom = 1.0, x = 0.5, y = 0.5, look = "Original", dissolve = false
  var title = "", color = 0, font = 0.09, tx = 0.5, ty = 0.75, appear = 0.0, disappear = 1.0
  var duration: Double { time((end - start) / rate).seconds }
  var detached: Bool?, silent: Bool?, audioIn: Double?, audioOut: Double?
  var styling: Lettering?
  var beatTransition: BeatTransition?
  var strength: Double?
  var typeStyle: Lettering {
    get { styling ?? Lettering() }
    set { styling = newValue }
  }
  static let looks = [
    "Original", "Vivid", "Sunset", "Glacier", "Velvet", "Cinema", "Bloom", "Dusk", "Honey",
    "Marine", "Paper", "Sepia", "Silvertone", "Mono", "Chrome", "Fade", "Noir", "Instant",
    "Process", "Tonal", "Transfer",
  ]
  static let colors: [UIColor] = [
    .white, .yellow, .systemMint, .systemPink, .black, .systemOrange, .cyan, .systemPurple,
    .systemRed, .systemGreen,
  ]
}
struct Project: Codable, Identifiable, Equatable {
  var id = UUID(), name = "Untitled", updated = Date(), clips = [Clip](),
    canvas = CanvasSize.vertical
  var audioGroups: [AudioGroup]?
  var rippleAudio: Bool?
  var beatMap: BeatMap?
  var captions: Captions?
  var layers: [Sound]?
  var sounds: [Sound] {
    get { layers ?? [] }
    set { layers = newValue }
  }
  var music: String?, musicVolume = 0.45
  var folder: URL { root.appendingPathComponent(id.uuidString) }
  var json: URL { folder.appendingPathComponent("edit.json") }
  func overlap(_ i: Int) -> Double {
    guard i > 0, clips[i - 1].dissolve else { return 0 }
    return time(min(0.45, clips[i - 1].duration / 3, clips[i].duration / 3)).seconds
  }
  func offset(_ i: Int) -> Double {
    clips.prefix(i).reduce(0) { $0 + $1.duration }
      - (0...i).reduce(0) { $0 + ($1 < clips.count ? overlap($1) : 0) }
  }
  var duration: Double { offset(clips.count) }
  func save() throws {
    try files.createDirectory(at: folder, withIntermediateDirectories: true)
    try JSONEncoder().encode(self).write(to: json, options: .atomic)
  }
  static func all() -> [Project] {
    ((try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []).compactMap {
      try? JSONDecoder().decode(
        Project.self, from: Data(contentsOf: $0.appendingPathComponent("edit.json")))
    }.sorted { $0.updated > $1.updated }
  }
}
