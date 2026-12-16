#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# The Zig FFI purity audit is scoped to src/interface/ffi/. Positive control:
# I/O in an ordinary Zig program elsewhere passes. Negative control: I/O in an
# FFI module (any depth) is refused, so the gate is shown able to fail.
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
CHECKER="$repo/scripts/check-ffi-purity.sh"
audit="$repo/.github/workflows/main-estate-audit.yml"
FIXTURE=$(mktemp -d)
trap 'rm -rf "$FIXTURE"' EXIT
git -C "$FIXTURE" init -q
git -C "$FIXTURE" config user.name "RSR fixture"
git -C "$FIXTURE" config user.email "fixture@example.invalid"
mkdir -p "$FIXTURE/src/cli" "$FIXTURE/src/interface/ffi/src"

# The workflow must run the script, not carry its own unscoped copy.
grep -q 'scripts/check-ffi-purity.sh' "$audit" \
    || { echo "FAIL: main-estate-audit.yml does not run scripts/check-ffi-purity.sh" >&2; exit 1; }
if grep -qE "git grep .*std\\\\\.fs" "$audit"; then
    echo "FAIL: main-estate-audit.yml still carries an inline unscoped std.fs grep" >&2; exit 1
fi

# No tracked Zig at all.
"$CHECKER" "$FIXTURE" | grep -q '^PASS:'

# Positive control: a Zig CLI outside the FFI tree may use std.fs and std.io.
printf '%s\n' 'const std = @import("std");' 'pub fn main() !void { _ = std.fs.cwd(); _ = std.io.getStdOut(); }' > "$FIXTURE/src/cli/main.zig"
# A pure FFI module is fine.
printf '%s\n' 'const std = @import("std");' 'export fn f() u8 { _ = std.mem.span; return 0; }' > "$FIXTURE/src/interface/ffi/src/main.zig"
git -C "$FIXTURE" add -A
"$CHECKER" "$FIXTURE" | grep -q '^PASS:' \
    || { echo "FAIL: checker rejected std.fs/std.io outside the FFI tree" >&2; exit 1; }

# Negative controls: I/O inside the FFI tree, at the top and nested.
printf '%s\n' 'const std = @import("std");' 'export fn g() void { _ = std.fs.cwd(); }' > "$FIXTURE/src/interface/ffi/src/io.zig"
git -C "$FIXTURE" add -A
if "$CHECKER" "$FIXTURE" > "$FIXTURE/nested.out" 2>&1; then
    echo "FAIL: checker accepted std.fs in a nested FFI module" >&2; exit 1
fi
grep -q 'src/interface/ffi/src/io.zig' "$FIXTURE/nested.out"
git -C "$FIXTURE" rm -qf src/interface/ffi/src/io.zig
printf '%s\n' 'pub fn x() void { _ = std.io.getStdErr(); }' > "$FIXTURE/src/interface/ffi/build.zig"
git -C "$FIXTURE" add -A
if "$CHECKER" "$FIXTURE" > "$FIXTURE/top.out" 2>&1; then
    echo "FAIL: checker accepted std.io in a top-level FFI module" >&2; exit 1
fi
grep -q 'src/interface/ffi/build.zig' "$FIXTURE/top.out"
echo "PASS: check_ffi_purity"
