import AVFoundation
import PhotosUI
import SwiftUI

@main struct SpliceletApp: App {
  var body: some Scene { WindowGroup { Studio().preferredColorScheme(.dark).tint(lime) } }
}

struct Landscape: View {
  var dusk = false
  var body: some View {
    Canvas { ctx, size in
      let w = size.width
      let h = size.height
      let sky: [Color] =
        dusk
        ? [.indigo, .pink, .orange]
        : [
          Color(red: 0.28, green: 0.21, blue: 0.72), lilac, Color(red: 1, green: 0.72, blue: 0.57),
        ]
      ctx.fill(
        Path(CGRect(origin: .zero, size: size)),
        with: .linearGradient(
          .init(colors: sky), startPoint: .zero, endPoint: .init(x: 0, y: h * 0.8)))
      let d = min(w, h) * 0.34
      ctx.fill(
        Path(
          ellipseIn: CGRect(x: w * (dusk ? 0.22 : 0.7) - d / 2, y: h * 0.18, width: d, height: d)),
        with: .color(.init(red: 1, green: 0.93, blue: 0.67)))
      for i in 0..<5 {
        var p = Path()
        p.move(to: .init(x: 0, y: h))
        for j in 0...120 {
          let x = Double(j) / 120
          let z = Double(i)
          let phase = x * 7 + z * 2 + (dusk ? 3 : 0)
          let y =
            0.48 + z * 0.098 + 0.094 * sin(phase) + 0.035 * cos(phase * 2.3) + 0.007
            * sin(phase * 13)
          p.addLine(to: .init(x: w * x, y: h * y))
        }
        p.addLine(to: .init(x: w, y: h))
        p.closeSubpath()
        ctx.fill(
          p,
          with: .color(
            Color(hue: dusk ? 0.92 : 0.71, saturation: 0.52, brightness: 0.73 - Double(i) * 0.14)))
      }
    }
  }
}
@MainActor func sample() async throws -> Project {
  var p = Project(name: "Afterglow")
  for i in 0...1 {
    let renderer = ImageRenderer(content: Landscape(dusk: i == 1).frame(width: 1080, height: 1920))
    guard let cg = renderer.cgImage else { throw failure("Cannot draw sample.") }
    try files.createDirectory(at: p.folder, withIntermediateDirectories: true)
    let file = "scene\(i).mov"
    try await Media.still(CIImage(cgImage: cg), to: p.folder.appendingPathComponent(file))
    var c = Clip(file: file, length: 3, end: 3)
    c.title = i == 0 ? "AFTERGLOW" : "GOLDEN HOUR"
    c.dissolve = i == 0
    c.font = 0.085
    p.clips.append(c)
  }
  try p.save()
  return p
}
struct Studio: View {
  @State var projects = Project.all()
  @State var current: Project?
  @State var deleting: Project?
  @State var items = [PhotosPickerItem]()
  @State var busy = false
  @State var error = ""
  func create(_ demo: Bool) {
    busy = true
    Task {
      defer {
        busy = false
        items = []
      }
      do {
        if demo {
          current = try await sample()
        } else {
          current = try await Media.load(items, into: Project(name: "Edit \(projects.count+1)"))
        }
      } catch { self.error = error.localizedDescription }
    }
  }
  var body: some View {
    ZStack {
      ink.ignoresSafeArea()
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          HStack(spacing: 9) {
            HStack(spacing: 3) {
              ForEach(0..<3) { i in
                Capsule().fill([lilac, .white, lime][i]).frame(width: 6, height: 23)
              }
            }.rotationEffect(.degrees(26)).padding(.horizontal, 4)
            Text("Splicelet").font(.system(size: 27, weight: .heavy)).tracking(-1)
            Spacer()
            Image(systemName: "iphone").foregroundStyle(.secondary)
            Text("On device").font(.caption).foregroundStyle(.secondary)
          }.padding(.vertical, 10)
          PhotosPicker(
            selection: $items, selectionBehavior: .ordered, matching: .any(of: [.videos, .images]),
            preferredItemEncoding: .current
          ) {
            ZStack(alignment: .bottomLeading) {
              Landscape()
              LinearGradient(
                colors: [.clear, .black.opacity(0.74)], startPoint: .center, endPoint: .bottom)
              HStack {
                VStack(alignment: .leading, spacing: 5) {
                  Text("New project").font(.system(size: 29, weight: .bold)).tracking(-0.8)
                  Text("Choose videos and photos").font(.subheadline)
                }
                Spacer()
                Image(systemName: "plus").font(.title2.bold()).foregroundStyle(.black).frame(
                  width: 52, height: 52
                ).background(lime, in: Circle())
              }.padding(20)
            }.frame(height: 208).clipShape(.rect(cornerRadius: 26))
              .contentShape(RoundedRectangle(cornerRadius: 26))
          }.buttonStyle(.plain)
          HStack {
            Text("Projects").font(.title2.bold())
            Text("\(projects.count)").font(.caption.bold()).padding(7).background(
              panel, in: Circle())
            Spacer()
            Button("Try demo") { create(true) }.font(.subheadline.bold())
          }
          if projects.isEmpty {
            VStack(spacing: 12) {
              Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(lilac)
              Text("Your edits will appear here").font(.headline)
              Text("Drafts save automatically on this iPhone.").font(.subheadline).foregroundStyle(
                .secondary)
            }.frame(maxWidth: .infinity).padding(.vertical, 48).background(
              panel, in: .rect(cornerRadius: 22))
          }
          LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 20) {
            ForEach(projects) { p in
              if let c = p.clips.first {
                VStack(alignment: .leading, spacing: 8) {
                  Button {
                    current = p
                  } label: {
                    Thumb(project: p, clip: c).frame(height: 145).clipShape(.rect(cornerRadius: 18))
                      .overlay(alignment: .bottomTrailing) {
                        Text(stamp(p.duration)).font(.caption2.monospacedDigit()).padding(5)
                          .background(.black.opacity(0.7), in: Capsule()).padding(8)
                      }
                      .contentShape(RoundedRectangle(cornerRadius: 18))
                  }.buttonStyle(.plain)
                    .accessibilityLabel("Open " + p.name)
                  HStack {
                    Text(p.name).font(.headline).lineLimit(1)
                    Spacer()
                    Menu {
                      Button("Delete project", role: .destructive) { deleting = p }
                    } label: {
                      Image(systemName: "ellipsis").frame(width: 36, height: 30)
                    }
                  }
                }
              }
            }
          }
        }.padding(20)
      }.disabled(busy)
      if busy {
        ProgressView("Preparing clips…").padding(26).background(
          .regularMaterial, in: .rect(cornerRadius: 20))
      }
    }
    #if DEBUG
      .task { await verify() }
    #endif
    .onChange(of: items) { if !items.isEmpty { create(false) } }.fullScreenCover(
      item: $current, onDismiss: { projects = Project.all() }
    ) { p in Editor(project: p).preferredColorScheme(.dark).tint(lime) }
    .alert(
      "Delete this draft?",
      isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
      presenting: deleting
    ) { p in
      Button("Delete", role: .destructive) {
        do {
          try files.removeItem(at: p.folder)
          projects = Project.all()
        } catch { self.error = error.localizedDescription }
      }
      Button("Cancel", role: .cancel) {}
    }
    .alert(
      "Couldn’t create project",
      isPresented: Binding(get: { !error.isEmpty }, set: { _ in error = "" })
    ) {
      Button("OK") {}
    } message: {
      Text(error)
    }
  }
}
