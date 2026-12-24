import CryptoKit
import Foundation

struct Finding: Identifiable {
  let id = UUID()
  var name: String
  var detail: String
  var path: String?
  init(_ name: String, _ detail: String, _ path: String? = nil) {
    self.name = name
    self.detail = detail
    self.path = path
  }
}
func category(_ p: String) -> Int {
  let name = (p as NSString).lastPathComponent
  if name.hasPrefix("claude-") && name.count > 7 && name.dropFirst(7).allSatisfy({ $0.isNumber }) {
    return 1
  }
  let bytes = Array((p + "/").utf8)
  return Int(aut_category(bytes, bytes.count))
}
func shellOutput(_ exe: String, _ args: [String]) -> String? {
  let proc = Process()
  let pipe = Pipe()
  proc.executableURL = URL(fileURLWithPath: exe)
  proc.arguments = args
  proc.standardOutput = pipe
  proc.standardError = FileHandle.nullDevice
  do {
    try proc.run()
    DispatchQueue.global().asyncAfter(deadline: .now() + 20) {
      if proc.isRunning { proc.terminate() }
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    proc.waitUntilExit()
    return proc.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
  } catch { return nil }
}
struct Candidate {
  var path: String
  var size: UInt64
  var alloc: UInt64
  var priv: Int64
}
final class Audit {
  let token: DispatchWorkItem
  var pool = [UInt64: [Candidate]](), known: UInt64 = 0, unknown: UInt64 = 0, skipped = 0, files = 0
  var minimum: UInt64 = 1_000_000
  var progress: (String) -> Void = { _ in }
  init(_ token: DispatchWorkItem) { self.token = token }
  func inspect(_ root: String, duplicates: Bool) -> [Finding] {
    if !duplicates { minimum = 0 }
    let errors = inspect_tree(
      root, Unmanaged.passUnretained(self).toOpaque(),
      { ptr, name, size, alloc, priv, _ in
        let a = Unmanaged<Audit>.fromOpaque(ptr!).takeUnretainedValue()
        if a.token.isCancelled { return 0 }
        a.files += 1
        if a.files % 20000 == 0 { a.progress("Checked \(a.files.formatted()) files") }
        if priv < 0 { a.unknown += alloc } else { a.known += min(alloc, UInt64(priv)) }
        if a.minimum > 0, size >= a.minimum, let name, let p = String(validatingUTF8: name) {
          a.pool[size, default: []].append(Candidate(path: p, size: size, alloc: alloc, priv: priv))
        }
        return 1
      }, duplicates ? 0 : 1)
    skipped += Int(errors)
    if !duplicates {
      return [
        Finding(
          human(known) + " estimated recoverable",
          "Private blocks in single-link files. APFS snapshots or open files may retain space.",
          root),
        Finding(
          human(unknown) + " unverified allocation",
          "Private size unavailable for these blocks. Hard links and empty files excluded. \(skipped) skipped."
        ),
      ]
    }
    var results = [Finding]()
    var groups = 0
    let sizes = pool.keys.filter { pool[$0]!.count > 1 }.sorted(by: >)
    for size in sizes {
      if token.isCancelled { break }
      var hashes = [SHA256.Digest: [Candidate]]()
      for c in pool[size]! {
        if token.isCancelled { break }
        if let hash = digest(c) { hashes[hash, default: []].append(c) } else { skipped += 1 }
      }
      for set in hashes.values where set.count > 1 {
        groups += 1
        for c in set.sorted(by: { $0.path < $1.path }) {
          results.append(Finding("Group \(groups)   ·   \(human(size)) per file", c.path, c.path))
        }
      }
    }
    return [
      Finding(
        "\(groups) duplicate groups",
        "Equal size and SHA-256 contents. \(skipped) skipped or changed. Hard links and cloud placeholders excluded. Copies can share blocks."
      )
    ] + results
  }
  func digest(_ c: Candidate) -> SHA256.Digest? {
    let fd = open(c.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    let f = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? f.close() }
    var s = stat()
    var end = stat()
    guard fstat(fd, &s) == 0, s.st_mode & S_IFMT == S_IFREG, s.st_nlink == 1, s.st_size == c.size,
      s.st_flags & UInt32(SF_DATALESS) == 0
    else { return nil }
    var hash = SHA256()
    var remaining = c.size
    do {
      while remaining > 0 {
        if token.isCancelled { return nil }
        guard let data = try f.read(upToCount: Int(min(1_048_576, remaining))), !data.isEmpty else {
          return nil
        }
        hash.update(data: data)
        remaining -= UInt64(data.count)
      }
      guard lstat(c.path, &end) == 0, s.st_dev == end.st_dev, s.st_ino == end.st_ino,
        s.st_size == end.st_size, s.st_ctimespec.tv_sec == end.st_ctimespec.tv_sec,
        s.st_ctimespec.tv_nsec == end.st_ctimespec.tv_nsec
      else { return nil }
      return hash.finalize()
    } catch { return nil }
  }
}
func inventory(_ entries: [Entry], ai: Bool) -> [Finding] {
  let labels = [
    "", "Claude", "Codex", "Cursor", "Ollama", "LM Studio", "Build output", "Dependencies",
    "Package cache",
  ]
  var results = [Finding]()
  var seen = Set<String>()
  for e in entries where e.dir {
    let code = category(e.path)
    if code > 0 && (code <= 5) == ai {
      results.append(Finding(labels[code] + "   ·   " + human(e.bytes), e.path, e.path))
    }
    if !ai && e.name == "worktrees" && e.parent.hasSuffix("/.git") {
      let fm = FileManager.default
      for item in (try? fm.contentsOfDirectory(atPath: e.path)) ?? [] {
        let meta = e.path + "/" + item
        guard !fm.fileExists(atPath: meta + "/locked"),
          let raw = try? String(contentsOfFile: meta + "/gitdir", encoding: .utf8)
        else { continue }
        let dest = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard dest.hasPrefix("/"), seen.insert(dest).inserted else { continue }
        let missing = !fm.fileExists(atPath: dest)
        let folder = (dest as NSString).deletingLastPathComponent
        let date = (try? fm.attributesOfItem(atPath: meta + "/index")[.modificationDate]) as? Date
        if missing || (date?.timeIntervalSinceNow ?? 0) < -7_776_000 {
          results.append(
            Finding(
              missing
                ? "Missing worktree · check mounted drives" : "Worktree index idle for 90+ days",
              folder + " · Verify changes before cleanup.", missing ? meta : folder))
        }
      }
    }
  }
  return results
}
struct Handle {
  var app: String
  var size: Int64
}
func writers(_ lines: String, _ root: String) -> [String: Handle] {
  var pid = ""
  var cmd = ""
  var access = ""
  var size: Int64 = 0
  var out = [String: Handle]()
  let prefix = root == "/" ? "/" : root + "/"
  for l in lines.split(separator: "\n") {
    let v = String(l.dropFirst())
    switch l.first {
    case "p": pid = v
    case "c": cmd = v
    case "f":
      access = ""
      size = 0
    case "a": access = v
    case "s": size = Int64(v) ?? 0
    case "n":
      if (access == "u" || access == "w") && (v == root || v.hasPrefix(prefix)) {
        out[v] = Handle(
          app: cmd + " (" + pid + ")" + (out[v].map { ", " + $0.app } ?? ""), size: size)
      }
    default: break
    }
  }
  return out
}
func growth(_ root: String) -> [Finding] {
  let p =
    root == dataRoot
    ? "/" : root.hasPrefix(dataRoot + "/") ? String(root.dropFirst(dataRoot.count)) : root
  func sample() -> [String: Handle]? {
    shellOutput("/usr/sbin/lsof", ["-nP", "-Fpcfasn"]).map { writers($0, p) }
  }
  guard let first = sample() else {
    return [Finding("Activity unavailable", "Could not read open files.")]
  }
  let start = Date()
  Thread.sleep(forTimeInterval: 4)
  guard let last = sample() else { return [Finding("Second sample unavailable", "Try again.")] }
  let elapsed = Date().timeIntervalSince(start)
  var list = [(Int64, Finding)]()
  for (file, h) in last {
    let delta = first[file].map { max(0, h.size - $0.size) }
    let rate = delta.map { human(UInt64(Double($0) / elapsed)) + "/s" } ?? "New handle"
    list.append((delta ?? 0, Finding(rate + "   ·   " + h.app, file, file)))
  }
  return [
    Finding(
      "Writable handles · \(Int(elapsed)) seconds",
      "Growth by file, largest first. A writable handle suggests a possible writer. Short-lived writes may be missed."
    )
  ] + list.sorted { $0.0 > $1.0 }.map { $0.1 }
}
func below(_ bytes: UInt64, _ limit: Int) -> Bool {
  limit > 0 && bytes < UInt64(limit) * 1_000_000_000
}
