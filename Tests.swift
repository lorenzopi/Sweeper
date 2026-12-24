import Foundation

let dataRoot = "/System/Volumes/Data"
@main struct Tests {
  static func main() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let a = root.appendingPathComponent("a")
    let b = root.appendingPathComponent("b")
    let c = root.appendingPathComponent("c")
    let bytes = Data(repeating: 45, count: 2_000_000)
    try bytes.write(to: a)
    try bytes.write(to: b)
    try Data(repeating: 44, count: 2_000_000).write(to: c)
    func audit() -> Audit { Audit(DispatchWorkItem {}) }
    let found = audit().inspect(root.path, duplicates: true)
    precondition(found.count == 3 && !found.contains { $0.path == c.path })
    print(audit().inspect(a.path, duplicates: false).map { $0.name })
    let copy = root.appendingPathComponent("clone")
    if clonefile(a.path, copy.path, 0) == 0 {
      let test = audit()
      print(test.inspect(a.path, duplicates: false).map { $0.name })
      precondition(test.known == 0)
    }
    try fm.linkItem(at: b, to: root.appendingPathComponent("link"))
    try fm.createSymbolicLink(at: root.appendingPathComponent("sym"), withDestinationURL: c)
    precondition(!audit().inspect(root.path, duplicates: true).contains { $0.path == b.path })
    for (i, p) in [
      "/private/tmp/claude-1234", "/home/.codex", "/home/.cursor", "/home/.ollama",
      "/home/.cache/lm-studio", "/a/target", "/a/node_modules", "/a/.cache/uv",
    ].enumerated() { precondition(category(p) == i + 1) }
    let w = writers("p10\ncApp\nf1\naw\ns30\nn/tmp/a\nf2\nar\ns99\nn/tmp/b\n", "/tmp")
    precondition(w.count == 1 && w["/tmp/a"]?.size == 30)
    precondition(aut_age(0) == 0 && aut_age(29) == 2 && aut_age(180) == 4)
    precondition(below(999_999_999, 1) && !below(1_000_000_000, 1) && !below(0, 0))
    precondition(category("/private/tmp/claude-1234/project/build") == 6)
    let meta = root.appendingPathComponent("repo/.git/worktrees/test")
    try fm.createDirectory(at: meta, withIntermediateDirectories: true)
    try (root.path + "/missing/.git").write(
      to: meta.appendingPathComponent("gitdir"), atomically: true, encoding: .utf8)
    let scan = Scan()
    _ = scan.run(root.path)
    precondition(scan.worktrees.count == 1)
    let gitEntries = scan.worktrees.map { Entry(path: $0, bytes: 0, dir: true) }
    precondition(inventory(gitEntries, ai: false).count == 1)
    try Data().write(to: meta.appendingPathComponent("locked"))
    precondition(inventory(gitEntries, ai: false).isEmpty)
    print("PASS")
  }
}
