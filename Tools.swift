import SwiftUI

let ages: [Color] = [.red, .orange, .yellow, .teal, .indigo]
func shade(_ e: Entry, _ index: Int, _ heat: Bool) -> Color {
  if !heat { return colors[index % 6] }
  guard let date = e.modified else { return .gray }
  return ages[Int(aut_age(UInt64(max(0, -date.timeIntervalSinceNow) / 86400)))].opacity(0.8)
}
enum Tool: String, CaseIterable {
  case space = "Reclaimable"
  case copies = "Duplicates"
  case ai = "AI workspaces"
  case dev = "Developer"
  case writers = "Writers"
  case docker = "Docker images"
}
func dockerImages() -> [Finding] {
  let candidates = [
    "/usr/local/bin/docker", "/opt/homebrew/bin/docker",
    NSHomeDirectory() + "/.orbstack/bin/docker",
    "/Applications/Docker.app/Contents/Resources/bin/docker",
  ]
  guard let exe = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }),
    let images = shellOutput(
      exe, ["image", "ls", "-a", "--format", "{{.Repository}}:{{.Tag}}   {{.ID}}   {{.Size}}"])
  else {
    return [Finding("Docker unavailable", "Check the Docker CLI and the active engine connection.")]
  }
  let summary =
    shellOutput(exe, ["system", "df", "--format", "{{.Type}}   {{.Reclaimable}}"])
    ?? "Space estimate unavailable"
  return [Finding("Engine-wide reclaimable space", summary)]
    + images.split(separator: "\n").map { Finding(String($0), "Image layers can be shared.") }
}
extension Model {
  func analyze(_ tool: Tool) {
    analysisJob?.cancel()
    let token = DispatchWorkItem {}
    analysisJob = token
    let p = selection?.path ?? path
    let cache = all
    let git = worktrees
    scope = p
    report = []
    toolName = tool.rawValue
    working = true
    showReport = true
    detail = tool == .writers ? "Sampling writable files…" : "Inspecting…"
    let threshold = minBytes
    DispatchQueue.global(qos: .utility).async {
      let audit = Audit(token)
      audit.progress = { value in
        DispatchQueue.main.async { if !token.isCancelled { self.detail = value } }
      }
      var results = [Finding]()
      switch tool {
      case .space, .copies:
        audit.minimum = UInt64(threshold)
        results = audit.inspect(p, duplicates: tool == .copies)
      case .ai, .dev:
        var items = cache.filter { $0.path == p || $0.path.hasPrefix(p + "/") }
        let ids = Set(items.map { $0.path })
        for g in git where g.hasPrefix(p + "/") && !ids.contains(g) {
          items.append(Entry(path: g, bytes: 0, dir: true))
        }
        results = inventory(items, ai: tool == .ai)
        results.insert(
          Finding(
            tool == .ai ? "Recognized AI storage" : "Review before removing",
            "Matches from the scan, including nested folders of at least 1 MB. Sizes can overlap. Worktree clues require verification."
          ), at: 0)
      case .docker: results = dockerImages()
      case .writers: results = growth(p)
      }
      let final = results
      DispatchQueue.main.async {
        if !token.isCancelled {
          self.report = final
          self.working = false
        }
      }
    }
  }
}
struct ToolRow: View {
  @ObservedObject var m: Model
  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        ForEach(Tool.allCases, id: \.self) { tool in
          Button(tool.rawValue) { m.analyze(tool) }.disabled(m.busy && tool != .docker)
        }
        Spacer()
        Toggle("File age", isOn: $m.heat).toggleStyle(.switch)
      }
      if m.heat {
        HStack {
          Text("Modified").foregroundStyle(.secondary)
          ForEach(0..<5) { i in
            Circle().fill(ages[i]).frame(width: 10)
            Text(["Today (<24h)", "1–6 days", "7–29 days", "30–179 days", "180+ days"][i])
          }
          Text("Folder dates use directory metadata.").foregroundStyle(.secondary)
        }.font(.caption)
      }
    }.sheet(isPresented: $m.showReport, onDismiss: { m.analysisJob?.cancel() }) {
      VStack(alignment: .leading, spacing: 14) {
        HStack {
          Text(m.toolName).font(.title2.bold())
          Spacer()
          if m.toolName == Tool.copies.rawValue {
            Picker("Minimum", selection: $m.minBytes) {
              Text("1 byte").tag(1)
              Text("1 MB").tag(1_000_000)
              Text("100 MB").tag(100_000_000)
            }.frame(width: 185).disabled(m.working)
            Button("Run again") { m.analyze(.copies) }.disabled(m.working)
          }
          Button(m.working ? "Cancel" : "Done") {
            m.analysisJob?.cancel()
            m.showReport = false
          }.keyboardShortcut(.cancelAction)
        }
        Text(m.toolName == Tool.docker.rawValue ? "Current Docker context" : m.scope)
          .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        if m.working {
          Spacer()
          ProgressView(m.detail).frame(maxWidth: .infinity)
          Spacer()
        } else {
          List(m.report) { item in
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(item.name).bold()
                Text(item.detail).foregroundStyle(.secondary).textSelection(.enabled)
              }
              Spacer()
              if let path = item.path {
                Button("Reveal") {
                  NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                }
              }
            }.padding(.vertical, 5)
          }
        }
      }.padding(22).frame(width: 760, height: 500)
    }
  }
}
final class Meter: ObservableObject {
  @Published var free: UInt64 = 0
  @Published var limit: Int = UserDefaults.standard.object(forKey: "limitGB") as? Int ?? 25 {
    didSet {
      UserDefaults.standard.set(limit, forKey: "limitGB")
      refresh()
    }
  }
  var low = false
  var alert: NSAlert?
  var timer: Timer?
  init() {
    timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
      self?.refresh()
    }
    DispatchQueue.main.async { self.refresh() }
  }
  func refresh() {
    guard
      let n = (try? FileManager.default.attributesOfFileSystem(forPath: dataRoot)[.systemFreeSize])
        as? NSNumber
    else { return }
    free = n.uint64Value
    let now = below(free, limit)
    if now && !low {
      let a = NSAlert()
      a.messageText = "Low disk space"
      a.informativeText =
        "The startup disk has " + human(free) + " free. Your alert threshold is \(limit) GB."
      a.addButton(withTitle: "Dismiss")
      alert = a
      a.buttons.first?.target = self
      a.buttons.first?.action = #selector(dismiss)
      a.window.center()
      a.window.orderFrontRegardless()
    }
    if !now { dismiss() }
    low = now
  }
  @objc func dismiss() {
    alert?.window.orderOut(nil)
    alert = nil
  }
}
struct MeterMenu: View {
  @ObservedObject var meter: Meter
  @Environment(\.openWindow) var openWindow
  var body: some View {
    Button("Open Sweeper") {
      openWindow(id: "main")
      NSApp.activate(ignoringOtherApps: true)
    }
    Text(human(meter.free) + " free on startup disk")
    Picker("Alert below", selection: $meter.limit) {
      ForEach([0, 5, 10, 20, 25, 50, 75, 100, 150, 200], id: \.self) { n in
        Text(n == 0 ? "Off" : "\(n) GB").tag(n)
      }
    }
    Button("Refresh") { meter.refresh() }
    Divider()
    Button("Quit Sweeper") { NSApp.terminate(nil) }
  }
}
