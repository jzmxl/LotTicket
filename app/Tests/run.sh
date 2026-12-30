#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)"
trap 'rm -rf "$BIN"' EXIT
${SWIFTC:-swiftc} -swift-version 5 Core/*.swift Tests/main.swift -o "$BIN/tests"
"$BIN/tests"
