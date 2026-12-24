# Sweeper

Sweeper is a read-only disk space analyzer for Apple silicon Macs. It uses Blood for the scan engine and treemap layout, SwiftUI for the Mac interface, and a C bridge for filesystem metadata.

## Build and test

Use macOS 27 or later with Xcode and the [Blood 0.0.22 compiler for macOS arm64](https://github.com/anomalyco/blood/releases/tag/v0.0.22). Extract the release into `.tool` so that `.tool/blood` is executable, or set `BLOOD` to the absolute path of the compiler.

```sh
bash test.sh
open Sweeper.app
```

The test script builds the app with an ad hoc signature and runs the Blood and Swift tests. Use `bash build.sh` for a normal build.

## Explore disk usage

Sweeper starts in the temporary directory. Choose Home, Data volume, or a folder. Select a tile to inspect it. Double-click to explore a folder. The map groups items beyond the largest 60. Rescan inside a folder for entries below 1 MB.

- **Reclaimable** estimates private APFS storage. Snapshots and open files can retain blocks. The estimate excludes hard links and separates unknown sizes.
- **Duplicates** groups files by size and streams matching candidates through SHA-256. The default minimum size is 1 MB. Compare metadata separately before removing copies.
- **AI workspaces** recognizes common local storage paths for Claude, Codex, Cursor, Ollama and LM Studio.
- **Developer** highlights build output and package caches. Review missing Git worktrees and those with an index older than 90 days before cleanup.
- **Docker images** queries the current Docker context. Shared layers can affect totals.
- **Writers** samples writable handles and file growth. Multiple processes can hold a file open and brief writes can escape detection.
- **File age** colors each item by its modification date. Directory timestamps describe the directory itself.

The menu bar checks startup disk space every 30 seconds while Sweeper runs. Change the default 25 GB warning or turn it off from the menu.

## Privacy

Scans run locally. The Docker tool uses your configured Docker context, which can point to a remote engine. macOS can restrict access to folders. Review skipped paths when interpreting results. Screenshots of scans can expose private filenames.
