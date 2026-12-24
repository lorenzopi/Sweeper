#!/bin/bash
set -eu
cd "$(dirname "$0")"
BLOOD="${BLOOD:-$PWD/.tool/blood}"
(cd sweep && "$BLOOD" check && "$BLOOD" test && "$BLOOD" build sweep --emit staticlib --emit-header ../engine.h -o ../engine.a)
app=Sweeper.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
cp Info.plist "$app/"
swift Icon.swift "$app/Resources/Sweeper.icns"
clang -O2 -c bridge.c
swiftc -O -import-objc-header bridge.h Scan.swift Analysis.swift Tools.swift App.swift bridge.o engine.a -o "$app/MacOS/Sweeper"
codesign --force --sign - Sweeper.app
codesign --verify --strict Sweeper.app
