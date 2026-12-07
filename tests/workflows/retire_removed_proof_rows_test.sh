#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# retire_removed_proof_rows_test.sh — scripts/retire-removed-proof-rows.sh retires exactly the
# proof-record rows whose file the mint removed, and nothing else. Each positive case has a
# control that must NOT change, so the test cannot pass by retiring everything or nothing.
set -uo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
tool="$repo/scripts/retire-removed-proof-rows.sh"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
fails=0
ok()  { echo "  PASS: $*"; }
bad() { echo "  FAIL: $*" >&2; fails=$((fails + 1)); }
# expect DESC WANT_COUNT FILE REMOVED... — the tool prints WANT_COUNT.
expect() {
    local desc="$1" want="$2" f="$3" got; shift 3
    got="$(bash "$tool" "$f" "$@" 2>"$work/err")"
    if [ "$got" = "$want" ]; then ok "$desc (retired $got)"; else bad "$desc: retired '$got', wanted $want"; fi
}

cat > "$work/needs.adoc" <<'ADOC'
= Proof needs

| # | Proof | Status | File

| ABI-1 | Non-null pointer proofs (`So (ptr /= 0)`) | Needed | `verification/proofs/idris2/ABI/Pointers.idr`
| ABI-2 | Memory layout | Needed | `verification/proofs/idris2/ABI/Layout.idr`
| TP-1 | Core data types | Needed | `verification/proofs/idris2/Types.idr`
| TP-2 | Public API type safety | Needed | `verification/proofs/lean4/ApiTypes.lean`
| NEAR-1 | A path that only shares a prefix | Needed | `src/interface-extra/x.idr`
| COAPT-1 | The Coaptation gate | Needed | `.machine_readable/coaptation/core/Coaptation.idr`
Prose that names `src/interface/` is not a row and is never touched.
ADOC
yes() { local d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
cp "$work/needs.adoc" "$work/a.adoc"
expect "removed directory + removed file retire their rows" 3 "$work/a.adoc" verification/proofs/idris2/ABI/ verification/proofs/idris2/Types.idr
retired_wording="| Retired | retired with the module (removed at mint, declared in (variant (paths :removed)))"
n_retired="$(grep -cF -- "$retired_wording" "$work/a.adoc")"
if [ "$n_retired" = 3 ]; then ok "the 3 rows now read Retired with the declared-removal wording"; else bad "retired wording count $n_retired != 3"; fi
yes "control: a row whose file survives is byte-identical" grep -qF "| TP-2 | Public API type safety | Needed | \`verification/proofs/lean4/ApiTypes.lean\`" "$work/a.adoc"
yes "control: a sibling that only shares a name prefix is not retired" grep -q '^| NEAR-1 .*| Needed |' "$work/a.adoc"
yes "control: a kept proof (Coaptation) is not retired" grep -q '^| COAPT-1 .*| Needed |' "$work/a.adoc"
yes "control: prose is untouched" grep -qF "Prose that names \`src/interface/\` is not a row" "$work/a.adoc"
if grep -q 'verification/proofs/idris2' "$work/a.adoc"; then bad "a retired row still names the removed path"; else ok "no retired row names the removed path"; fi
expect "a second run retires nothing (idempotent)" 0 "$work/a.adoc" verification/proofs/idris2/ABI/ verification/proofs/idris2/Types.idr

cp "$work/needs.adoc" "$work/b.adoc"
expect "a removed entry without a trailing slash covers its subtree" 2 "$work/b.adoc" verification/proofs/idris2/ABI
cp "$work/needs.adoc" "$work/c.adoc"
expect "control: nothing removed that a row names -> nothing retired" 0 "$work/c.adoc" build/container/ archetypes/
yes "control: the file is byte-identical when nothing was retired" cmp -s "$work/needs.adoc" "$work/c.adoc"
cp "$work/needs.adoc" "$work/d.adoc"
expect "src/interface-extra is retired only by its own path" 1 "$work/d.adoc" src/interface-extra/
cp "$work/needs.adoc" "$work/e.adoc"
expect "control: removing src/interface/ does not retire the sibling src/interface-extra/" 0 "$work/e.adoc" src/interface/
yes "control: the sibling row is still Needed after src/interface/ was removed" grep -q "^| NEAR-1 .*| Needed |" "$work/e.adoc"

if bash "$tool" "$work/missing.adoc" src/x/ >/dev/null 2>&1; then bad "control: a missing file exited 0"; else ok "control: a missing file is refused"; fi
if bash "$tool" >/dev/null 2>&1; then bad "control: no arguments exited 0"; else ok "control: no arguments is a usage error"; fi

[ "$fails" -eq 0 ] && { echo "retire_removed_proof_rows_test: all checks passed"; exit 0; }
echo "retire_removed_proof_rows_test: $fails check(s) FAILED" >&2; exit 1
