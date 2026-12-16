#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# Zig FFI modules must not do their own I/O: the ABI seam is pure, and any
# file or stream access belongs to the caller. This fails when a tracked Zig
# source under the FFI directory names std.fs or std.io.
#
# SCOPE is the FFI tree the template defines, src/interface/ffi/ (see
# README.adoc and .machine_readable/template-capability-gates.toml), and
# nothing else. An ordinary Zig program elsewhere in a repo (a CLI under
# src/cli/, say) legitimately reads files and writes to stdout; the audit
# used to match every tracked *.zig and so failed such repos.
#
# Usage: bash scripts/check-ffi-purity.sh [REPO_ROOT]
# Exit:  0 clean (or no FFI Zig) | 1 violation | 2 bad argument
set -euo pipefail

REPO_ROOT="${1:-.}"
FFI_DIR="src/interface/ffi"
if [ ! -d "$REPO_ROOT" ]; then
    echo "ERROR: repository path does not exist: $REPO_ROOT" >&2
    exit 2
fi

# git grep exits 1 when nothing matches (or no tracked file is in scope).
if hits=$(git -C "$REPO_ROOT" grep -n -E 'std\.fs|std\.io' -- "$FFI_DIR/**/*.zig" "$FFI_DIR/*.zig"); then
    printf '%s\n' "$hits"
    echo "::error::Zig FFI modules contain prohibited side-effects (std.fs/std.io) under $FFI_DIR/"
    exit 1
fi
echo "PASS: no std.fs/std.io in Zig FFI modules under $FFI_DIR/"
