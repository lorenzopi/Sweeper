import SwiftUI

let dataRoot = "/System/Volumes/Data"
let colors: [Color] = [
  .init(red: 0.05, green: 0.38, blue: 0.38), .init(red: 0.23, green: 0.31, blue: 0.65),
  .init(red: 0.58, green: 0.24, blue: 0.28), .init(red: 0.36, green: 0.26, blue: 0.58),
  .init(red: 0.54, green: 0.32, blue: 0.11), .init(red: 0.13, green: 0.34, blue: 0.51),
]
struct Tile: Identifiable {
  let id: Int, box: CGRect
}
func layout(_ weights: [UInt64], _ box: CGRect, _ base: Int = 0) -> [Tile] {
  if weights.isEmpty { return [] }
  if weights.count == 1 { return [Tile(id: base, box: box)] }
  let n = weights.count * 4
  var boxes = [Double](repeating: 0, count: n)
  aut_layout(weights, weights.count, &boxes, n, box.width, box.height)
  return weights.indices.map { i in
    let a = i * 4
    return Tile(
      id: i, box: CGRect(x: boxes[a], y: boxes[a + 1], width: boxes[a + 2], height: boxes[a + 3]))
  }
}
final class Model: ObservableObject {
  @Published var showErrors = false
  @Published var root = "/private/tmp"
  @Published var path = "/private/tmp"
  @Published var status = "Ready"
  @Published var busy = false
  @Published var rows = [Entry]()
  @Published var errors = [String]()
  @Published var size: UInt64 = 0
  @Published var free: UInt64 = 0
  @Published var capacity: UInt64 = 0
  @Published var selection: Entry?
  @Published var activity = ""
  @Published var query = ""
  @Published var heat = false
  @Published var showReport = false
  @Published var working = false
  @Published var scope = ""
  @Published var detail = ""
  @Published var toolName = ""
  @Published var report = [Finding]()
  @Published var minBytes = 1_000_000
  var analysisJob: DispatchWorkItem?
  var worktrees = Set<String>()
  var job: DispatchWorkItem?
  var all = [Entry]()
  func browse(_ p: String) {
    path = p
    selection = nil
    query = ""
    activity = ""
    rows = all.filter { $0.parent == p && $0.path != p }
    size = all.first { $0.path == p }?.bytes ?? 0
  }
  func scan(_ p: String) {
    job?.cancel()
    root = p
    path = p
    selection = nil
    query = ""
    activity = ""
    busy = true
    status = "Reading folders…"
    errors = []
    rows = []
    all = []
    size = 0
    let a = try? FileManager.default.attributesOfFileSystem(forPath: p)
    free = (a?[.systemFreeSize] as? NSNumber)?.uint64Value ?? 0
    capacity = (a?[.systemSize] as? NSNumber)?.uint64Value ?? 0
    let token = DispatchWorkItem {}
    job = token
    DispatchQueue.global(qos: .userInitiated).async {
      let scan = Scan()
      scan.tick = { count, n in
        if token.isCancelled { return false }
        DispatchQueue.main.async {
          if !token.isCancelled { self.status = "\(count.formatted()) entries  ·  \(human(n))" }
        }
        return true
      }
      let total = scan.run(p)
      if token.isCancelled { return }
      let sorted = scan.rows.sorted { $0.bytes > $1.bytes }
      DispatchQueue.main.async {
        guard !token.isCancelled else { return }
        self.all = sorted
        self.worktrees = scan.worktrees
        self.errors = scan.errors
        self.browse(p)
        self.size = total
        self.busy = false
        self.status = "Scan complete"
      }
    }
  }
  func check() {
    let p = selection?.path ?? path
    activity = "Checking open files…"
    DispatchQueue.global().async {
      let proc = Process()
      let pipe = Pipe()
      proc.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
      proc.arguments = ["-nP", "-Fpcn"]
      proc.standardOutput = pipe
      proc.standardError = FileHandle.nullDevice
      var names = Set<String>()
      var cmd = ""
      var pid = ""
      var message = "Could not check activity"
      let alias = p.hasPrefix(dataRoot + "/") ? String(p.dropFirst(dataRoot.count)) : p
      do {
        try proc.run()
        let content = String(
          decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        proc.waitUntilExit()
        for line in content.split(separator: "\n") {
          if line.first == "p" { pid = String(line.dropFirst()) }
          if line.first == "c" { cmd = String(line.dropFirst()) }
          if line.first == "n" {
            let f = String(line.dropFirst())
            if f == p || f.hasPrefix(p + "/") || f == alias || f.hasPrefix(alias + "/") {
              names.insert(cmd + " (" + pid + ")")
            }
          }
        }
        if !names.isEmpty {
          message = "Open by " + names.sorted().joined(separator: ", ")
        } else if !content.isEmpty {
          message = "No visible open handles. Other processes may be hidden."
        }
      } catch {}
      let result = message
      DispatchQueue.main.async {
        if (self.selection?.path ?? self.path) == p { self.activity = result }
      }
    }
  }
}
struct Dashboard: View {
  @StateObject var m = Model()
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack(spacing: 12) {
        Image(systemName: "rectangle.3.group.fill").font(.title).foregroundStyle(.mint)
        Text("Sweeper").font(.system(size: 26, weight: .bold, design: .rounded))
        Spacer()
        Button("Data volume") { m.scan(dataRoot) }
        Button("Home") { m.scan(NSHomeDirectory()) }
        Button("Temporary") { m.scan("/private/tmp") }
        Button("Choose folder…") {
          let panel = NSOpenPanel()
          panel.canChooseDirectories = true
          panel.canChooseFiles = false
          if panel.runModal() == .OK, let u = panel.url { m.scan(u.resolvingSymlinksInPath().path) }
        }
        Button(m.busy ? "Stop" : "Rescan") {
          if m.busy {
            m.job?.cancel()
            m.busy = false
            m.status = "Stopped"
          } else {
            m.scan(m.root)
          }
        }.keyboardShortcut("r").buttonStyle(.borderedProminent).tint(.teal)
      }
      HStack {
        Text(human(m.free) + " free").font(.title3.bold())
        Text("of " + human(m.capacity)).foregroundStyle(.secondary)
        Spacer()
        if m.busy { ProgressView().controlSize(.small) }
        Text(m.status).monospacedDigit()
        if !m.errors.isEmpty {
          Button("\(m.errors.count) skipped") { m.showErrors = true }.foregroundStyle(.orange)
        }
      }
      ProgressView(
        value: Double(m.capacity - min(m.free, m.capacity)), total: Double(max(1, m.capacity))
      ).tint(.orange)
      HStack {
        Button {
          m.browse((m.path as NSString).deletingLastPathComponent)
        } label: {
          Image(systemName: "chevron.left")
        }.disabled(m.path == m.root)
        Button("Root") { m.browse(m.root) }.disabled(m.path == m.root)
        Text(m.path).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
        Spacer()
        Text(human(m.size) + " mapped").bold()
      }
      ToolRow(m: m)
      HStack(spacing: 16) {
        map
        sidebar.frame(width: 300)
      }
      HStack {
        VStack(alignment: .leading) {
          Text(m.selection?.path ?? m.path).lineLimit(1).truncationMode(.middle).textSelection(
            .enabled)
          Text(
            m.activity.isEmpty
              ? "Select a tile to inspect it. Double-click a folder to explore." : m.activity
          ).lineLimit(2).foregroundStyle(.secondary).help(m.activity)
        }
        Spacer()
        Button("Check activity") { m.check() }
        Button("Show in Finder") {
          NSWorkspace.shared.activateFileViewerSelecting([
            URL(fileURLWithPath: m.selection?.path ?? m.path)
          ])
        }
      }
      Text(
        "Allocated sizes can include shared APFS blocks. The volume bar includes space outside this folder."
      ).font(.caption).foregroundStyle(.secondary)
    }.padding(24).frame(minWidth: 1030, minHeight: 610).preferredColorScheme(.dark)
      .onAppear { m.scan(m.root) }
      .sheet(isPresented: $m.showErrors) {
        VStack {
          Text("Skipped paths").font(.headline)
          List(m.errors, id: \.self) { Text($0).textSelection(.enabled) }
          Button("Done") { m.showErrors = false }
        }.padding().frame(width: 650, height: 420)
      }
  }
  func select(_ e: Entry) {
    m.selection = e
    m.activity = ""
  }
  func enter(_ e: Entry) {
    if e.dir {
      if e.bytes < 1_000_000 { m.scan(e.path) } else { m.browse(e.path) }
    } else {
      select(e)
    }
  }
  var sidebar: some View {
    VStack {
      TextField("Filter items in this folder", text: $m.query).textFieldStyle(.roundedBorder)
      ScrollView {
        LazyVStack(spacing: 2) {
          ForEach(
            Array(m.rows.enumerated()).filter {
              m.query.isEmpty || $0.element.name.localizedCaseInsensitiveContains(m.query)
            }, id: \.element.id
          ) { i, e in
            HStack {
              Image(systemName: e.dir ? "folder.fill" : "doc.fill").foregroundStyle(
                shade(e, i, m.heat))
              Text(e.name).lineLimit(1).truncationMode(.middle)
              Spacer()
              Text(human(e.bytes)).monospacedDigit()
              if e.dir {
                Button {
                  enter(e)
                } label: {
                  Image(systemName: "chevron.right")
                }.buttonStyle(.plain)
              }
            }.padding(8).background(
              m.selection?.id == e.id ? Color.white.opacity(0.14) : Color.clear,
              in: RoundedRectangle(cornerRadius: 6)
            ).contentShape(Rectangle()).onTapGesture(count: 2) { enter(e) }.onTapGesture {
              select(e)
            }.help(e.path)
          }
        }
      }
      if m.path != m.root { Button("Scan here to include small items") { m.scan(m.path) } }
    }
  }
  var map: some View {
    GeometryReader { g in
      let entries = Array(m.rows.prefix(60).filter { $0.bytes > 0 })
      let shown = entries.reduce(UInt64(0)) { $0 + $1.bytes }
      let rest = m.size - min(m.size, shown)
      let items = entries + (rest > 0 ? [Entry(path: "Other items", bytes: rest, dir: false)] : [])
      ZStack(alignment: .topLeading) {
        Color.black.opacity(0.18)
        if items.isEmpty {
          Text(m.busy ? m.status : "No measured items").frame(
            maxWidth: .infinity, maxHeight: .infinity)
        }
        ForEach(layout(items.map(\.bytes), CGRect(origin: .zero, size: g.size))) { t in
          let e = items[t.id]
          let r = t.box.insetBy(dx: 2, dy: 2)
          if t.box.width > 5 && t.box.height > 5 {
            RoundedRectangle(cornerRadius: 7).fill(
              t.id == entries.count ? Color.gray.opacity(0.4) : shade(e, t.id, m.heat)
            )
            .overlay {
              if r.width > 48 && r.height > 25 {
                VStack(spacing: 4) {
                  Text(e.name).bold().lineLimit(1).truncationMode(.middle)
                  if r.height > 48 { Text(human(e.bytes)).opacity(0.85) }
                }.font(.system(size: min(23, max(11, r.width / 10)))).padding(5)
              }
            }.overlay {
              RoundedRectangle(cornerRadius: 7).stroke(
                .white.opacity(m.selection?.id == e.id ? 1 : 0.08), lineWidth: 2)
            }
            .frame(width: r.width, height: r.height).help(e.name + " · " + human(e.bytes))
            .onTapGesture(count: 2) { if t.id < entries.count { enter(e) } else { m.scan(m.path) } }
            .onTapGesture { if t.id < entries.count { select(e) } }.offset(x: r.minX, y: r.minY)
          }
        }
      }
    }
  }
}
@main struct Sweeper: App {
  @StateObject var meter = Meter()
  var body: some Scene {
    MenuBarExtra {
      MeterMenu(meter: meter)
    } label: {
      Text((meter.low ? "⚠ " : "") + human(meter.free) + " free")
    }
    Window("Sweeper", id: "main") { Dashboard() }.defaultSize(width: 1180, height: 760)
  }
}
