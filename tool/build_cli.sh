#!/usr/bin/env bash
# Copyright 2026 Ferrite Engineering LLC
# SPDX-License-Identifier: Apache-2.0

# Build the headless `simcrux` CI binary.
#
# The build itself is crux-shared/tool/build-cli.sh, the suite's one CLI
# build: `dart build cli` (its header says why not `dart compile exe`), then
# the binary run with --version and --help. A binary that cannot print its
# own version is not worth signing; that is also the line the Homebrew
# formula's test block runs.
#
# `dart build cli` emits `<out>/bundle/bin/simcrux` plus a `lib/` directory
# of native assets, which the executable loads from `../lib/` relative to
# itself. SQLite is one of them (an sby task's `status.sqlite` is read
# through it), so the CLI ships as the whole `bundle/` directory, `bin/` and
# `lib/` together, never the bare executable. crux-shared/tool/
# check-cli-archive.sh checks that pairing here, reading the library names
# out of the executable itself, and the release runs the same check on the
# archive.
#
# This script is also the proof that `SimcruxCli`'s import closure is
# Flutter-free: a `package:flutter/...` import anywhere in it fails the
# build here, long before CI.
#
# Usage:
#   tool/build_cli.sh [output-dir]        # default: build/cli
#
# The result is <output-dir>/bundle/: bin/simcrux and the lib/ it loads.
set -euo pipefail

cd "$(dirname "$0")/.."

OUT_DIR="${1:-build/cli}"

crux-shared/tool/build-cli.sh . bin/simcrux.dart "${OUT_DIR}"

echo "==> native libraries"
crux-shared/tool/check-cli-archive.sh --exe bin/simcrux \
  --lib-refs --lib-ref-required sqlite3 "${OUT_DIR}/bundle"
