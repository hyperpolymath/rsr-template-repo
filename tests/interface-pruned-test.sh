#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# interface-pruned-test.sh — applicability controls for the template FFI tests.
#
# A removed interface has no FFI tests. An explicitly import-only interface
# carries its own Zig tests in place of the template export scaffold tests.
# Undeclared removals and explicit ABI exporters still require the scaffold.
# Usage: bash tests/interface-pruned-test.sh      Exit: 0 all hold | 1 a case failed
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'case "$WORK" in /*) [[ -d "$WORK" ]] && rm -rf -- "$WORK" ;; esac' EXIT
fails=0; n=0
ok()  { n=$((n+1)); printf '  PASS  %s\n' "$1"; }
bad() { n=$((n+1)); fails=$((fails+1)); printf '  FAIL  %s\n' "$1" >&2; }

# fixture NAME REMOVED_LIST SCAFFOLD(yes|no) — a repo with a deed and, optionally, the scaffold.
fixture() {
    local name="$1" removed="$2" scaffold="$3" d; d="$WORK/$name"
    mkdir -p "$d/scripts"
    cp "$REPO/scripts/interface-pruned.sh" "$REPO/scripts/deed-field.sh" "$d/scripts/"
    printf '(repo-deed\n  :schema-version "1.0.0"\n  (variant\n    (paths\n      :removed (%s))))\n' "$removed" > "$d/fixture_chora.deed"
    if [[ "$scaffold" == yes ]]; then mkdir -p "$d/src/interface/ffi"; fi
    printf '%s' "$d"
}
expect() { local got="$1" want="$2" label="$3"; if [[ "$got" == "$want" ]]; then ok "$label"; else bad "$label (wanted $want, got $got)"; fi; }
pruned() { local dir="$1"; (cd "$dir" && bash scripts/interface-pruned.sh "$dir" >/dev/null 2>&1); echo $?; }

# Skip direction: declared AND really absent -> pruned (exit 0).
d=$(fixture declared-absent '"src/interface/" "docs/x.adoc"' no)
expect "$(pruned "$d")" 0 "declared removal and scaffold absent -> pruned (the FFI test may be skipped, visibly)"
# Fail-closed directions: each must NOT be pruned (exit 1), so the FFI test runs and fails on its own.
d=$(fixture undeclared-absent '"docs/x.adoc"' no)
expect "$(pruned "$d")" 1 "scaffold missing WITHOUT a declaration -> not pruned (never skipped)"
d=$(fixture declared-present '"src/interface/"' yes)
expect "$(pruned "$d")" 1 "declared removal but the scaffold still exists -> not pruned"
d=$(fixture none-present '' yes)
expect "$(pruned "$d")" 1 "no declaration and the scaffold present (the template) -> not pruned"
# This very tree, whichever it is. The test ships to minted children, so it must not assume it
# runs in the template: a child that pruned the scaffold at mint (the julia-library, rust-cli
# and docs archetypes) is pruned, and that is the declared, correct state.
#   scaffold present -> never pruned (the template, or any child that kept it: its FFI test runs);
#   scaffold absent  -> must be pruned, i.e. the deed DECLARES the removal (never a silent skip).
if [[ -e "$REPO/src/interface" || -L "$REPO/src/interface" ]]; then
    expect "$(pruned "$REPO")" 1 "this tree has the interface scaffold: not pruned (its FFI test runs)"
else
    expect "$(pruned "$REPO")" 0 "this tree has no interface scaffold and its deed declares the removal: pruned (the FFI test is N/A, visibly)"
fi
# Control: the harness can observe the pruned outcome (0) and the not-pruned outcome (1) at all.
a=$(pruned "$WORK/declared-absent"); b=$(pruned "$WORK/undeclared-absent")
if [[ "$a" != "$b" ]]; then ok "control: the predicate distinguishes the two cases ($a vs $b)"; else bad "control: predicate gave the same answer for both"; fi

imports_only() { bash "$REPO/scripts/interface-import-only.sh" "$1" >/dev/null 2>&1; echo $?; }
d="$(fixture imports '' yes)"
printf '(repo-deed (rsr-profile :capabilities ("zig" "ffi")))\n' > "$d/fixture_chora.deed"
expect "$(imports_only "$d")" 0 "explicit FFI-only child uses its own tests"
mkdir "$d/archetypes"
expect "$(imports_only "$d")" 1 "template always checks its export scaffold"
rmdir "$d/archetypes"
printf '(repo-deed (rsr-profile :capabilities ("ffi" "abi")))\n' > "$d/fixture_chora.deed"
expect "$(imports_only "$d")" 1 "an ABI exporter still checks the scaffold"
printf '(repo-deed (rsr-profile :capabilities ("ffi") :add ("abi")))\n' > "$d/fixture_chora.deed"
expect "$(imports_only "$d")" 1 "adding ABI explicitly still checks the scaffold"
printf '(repo-deed (rsr-profile :capabilities ("ffi") :remove ("ffi")))\n' > "$d/fixture_chora.deed"
expect "$(imports_only "$d")" 1 "removing FFI cannot establish import-only FFI"
printf '(repo-deed (rsr-profile :preset "rust-ffi-lib" :capabilities ("ffi")))\n' > "$d/fixture_chora.deed"
expect "$(imports_only "$d")" 1 "a preset with ABI keeps the scaffold checks"
printf '(repo-deed (rsr-profile :capabilities ("zig")))\n' > "$d/fixture_chora.deed"
expect "$(imports_only "$d")" 1 "a child without an FFI declaration cannot skip the scaffold"
echo ""
if [[ "$fails" -eq 0 ]]; then echo "interface-pruned-test: $n checks passed"; exit 0; fi
echo "interface-pruned-test: $fails of $n checks FAILED" >&2; exit 1
