#!/bin/bash
set -eu
cd "$(dirname "$0")"
./build.sh
swiftc -import-objc-header bridge.h Scan.swift Analysis.swift Tests.swift bridge.o engine.a -o tests
./tests
