import Foundation

struct Entry: Identifiable {
  var path: String
  var bytes: UInt64
  var dir: Bool
  var modified: Date? {
    (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate]) as? Date
  }
  var id: String { path }
  var name: String { (path as NSString).lastPathComponent }
  var parent: String { (path as NSString).deletingLastPathComponent }
}
func human(_ n: UInt64) -> String {
  ByteCountFormatter.string(fromByteCount: Int64(clamping: n), countStyle: .decimal)
}
final class Scan {
  var links = Set<UInt64>(), rows = [Entry](), errors = [String]()
  var worktrees = Set<String>()
  var tick: (UInt64, UInt64) -> Bool = { _, _ in true }
  func run(_ path: String) -> UInt64 {
    traverse(
      path, Unmanaged.passUnretained(self).toOpaque(),
      { ptr, name, n, kind in
        let s = Unmanaged<Scan>.fromOpaque(ptr!).takeUnretainedValue()
        if kind == -2 { return s.links.insert(n).inserted ? 1 : 0 }
        guard let name, let p = String(validatingUTF8: name) else {
          s.errors.append("Unreadable filename")
          return 0
        }
        if kind == -3 {
          s.worktrees.insert(p)
        } else if kind == -1 {
          s.errors.append(p)
        } else {
          s.rows.append(Entry(path: p, bytes: n, dir: kind == 1))
        }
        return 1
      },
      { ptr, count, n in
        Unmanaged<Scan>.fromOpaque(ptr!).takeUnretainedValue().tick(count, n) ? 1 : 0
      })
  }
}
