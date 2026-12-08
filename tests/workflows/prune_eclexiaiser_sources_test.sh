#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# prune_eclexiaiser_sources_test.sh — scripts/prune-eclexiaiser-sources.sh drops exactly the
# [[functions]] entries whose source is gone, removes a manifest left with none, and leaves a
# manifest whose sources all exist byte-identical (so a mint that keeps the seam is unchanged).
set -uo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tool="$repo/scripts/prune-eclexiaiser-sources.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
fails=0
ok()  { echo "  PASS: $*"; }
bad() { echo "  FAIL: $*" >&2; fails=$((fails + 1)); }
cd "$work" || exit 1
mkdir -p src/a && : > src/a/real.zig
mk() { printf '[project]\nname = "x"\n\n[[functions]]\nname = "one"\nsource = "%s"\nenergy-budget-mj = 1.0\n\n[[functions]]\nname = "two"\nsource = "%s"\n\n[carbon]\nprovider = "static"\n' "$1" "$2" > "$3"; }
run() { bash "$tool" "$1" 2>/dev/null; }

mk src/a/real.zig src/a/real.zig all.toml; cp all.toml all.before
got="$(run all.toml)"
if [ "$got" = kept ] && cmp -s all.toml all.before; then ok "every source exists: kept, byte-identical"; else bad "all-exist case: '$got'"; fi

mk src/a/real.zig src/a/gone.zig half.toml
got="$(run half.toml)"
if [ "$got" = edited ] && grep -q 'name = "one"' half.toml && ! grep -q 'name = "two"' half.toml && grep -q '^\[carbon\]' half.toml && grep -q '^\[project\]' half.toml; then
    ok "one source gone: only that function is dropped, other tables stay"
else bad "half case: '$got'"; fi

mk src/a/gone.zig src/b/gone.zig none.toml
got="$(run none.toml)"
if [ "$got" = removed ] && [ ! -e none.toml ]; then ok "no source left: the manifest is removed"; else bad "none case: '$got'"; fi

# The spine's own manifest: removed when the seam is absent, kept when it is there.
cp "$repo/.machine_readable/configs/eclexiaiser.toml" spine.toml
got="$(run spine.toml)"
if [ "$got" = removed ]; then ok "the spine manifest names only seam sources, which are absent here: removed"; else bad "spine (no seam): '$got'"; fi
mkdir -p src/interface/ffi/src && : > src/interface/ffi/build.zig && : > src/interface/ffi/src/main.zig
cp "$repo/.machine_readable/configs/eclexiaiser.toml" spine2.toml; cp spine2.toml spine2.before
got="$(run spine2.toml)"
if [ "$got" = kept ] && cmp -s spine2.toml spine2.before; then ok "control: with the seam present the spine manifest is kept, byte-identical"; else bad "spine (seam): '$got'"; fi

# A path from the manifest is never run by a shell.
# shellcheck disable=SC2016  # a literal $( ... ) in the path is the point
mk 'src/a/$(touch pwned)' src/a/real.zig inj.toml
run inj.toml >/dev/null
if [ -e pwned ]; then bad "a source path was executed by a shell"; else ok "control: a source path with shell syntax is only ever tested, never run"; fi

printf '[project]\nname = "x"\n' > nofn.toml
if bash "$tool" nofn.toml >/dev/null 2>&1; then bad "control: a manifest with no [[functions]] was accepted"; else ok "control: a manifest with no [[functions]] is refused"; fi
if bash "$tool" absent.toml >/dev/null 2>&1; then bad "control: a missing file was accepted"; else ok "control: a missing file is refused"; fi
if bash "$tool" >/dev/null 2>&1; then bad "control: no arguments was accepted"; else ok "control: no arguments is a usage error"; fi

if [ "$fails" -eq 0 ]; then echo "prune_eclexiaiser_sources_test: all checks passed"; exit 0; fi
echo "prune_eclexiaiser_sources_test: $fails check(s) FAILED" >&2; exit 1
