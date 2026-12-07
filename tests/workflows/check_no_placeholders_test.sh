#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Controls for scripts/check-no-placeholders.sh, centred on one soundness hole:
# the "does this file hold a non-metasyntactic token" re-check used to end in
# `grep -q`. Under `set -o pipefail`, `-q` exits at the first match, the writer
# dies of SIGPIPE on its next write, the pipeline status is 141, the `if` reads
# false, and a real leak is MISSED. The race needs the writer to still have
# output pending, so it bites on files with many tokens (measured: about half of
# runs at 600-800 tokens, every run at 2000 and above). Without the planted
# failing fixtures below a PASS from the gate would prove nothing.
#
# Tokens are assembled at run time so this file carries no literal brace token
# for scripts/check-mint-tokens.sh to flag.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
GATE="$ROOT/scripts/check-no-placeholders.sh"
F=$(mktemp -d); trap 'rm -rf "$F"' EXIT
OPEN='{''{'; CLOSE='}''}'
tok() { printf '%s%s%s' "$OPEN" "$1" "$CLOSE"; }

# gate DIR — run the gate on DIR as a NON-template repo, caller's repo name unset.
gate() { env -u GITHUB_REPOSITORY bash "$GATE" "$1" >"$F/out" 2>&1; }
# mk NAME — a fresh git work tree (not named *-template-repo) with a README.
mk() { rm -rf "${F:?}/$1"; mkdir -p "$F/$1"; git -C "$F/$1" init -q; printf '= doc\n' > "$F/$1/README.adoc"; }
# repeat TOKEN N — N lines of TOKEN.
repeat() { awk -v t="$1" -v n="$2" 'BEGIN { for (i = 0; i < n; i++) print t }'; }
expect_fail() { # DIR WHAT [RUNS]
  local i rc runs="${3:-1}"
  for i in $(seq "$runs"); do
    # Exit 1 is the gate's "leak found"; 0 is a pass and 2 a setup error. Any
    # other status must not count as the gate catching a leak.
    rc=0; gate "$1" || rc=$?
    [ "$rc" -eq 1 ] || { echo "FAIL: gate exited $rc, wanted 1 ($2, run $i; 0 = passed a tree it must fail, 2 = setup error)" >&2; cat "$F/out" >&2; exit 1; }
  done
  echo "PASS: gate fails: $2"
}
expect_pass() { gate "$1" || { echo "FAIL: gate rejected $2" >&2; cat "$F/out" >&2; exit 1; }; echo "PASS: gate passes: $2"; }

REAL=$(tok REAL_TOKEN); META=$(tok PLACEHOLDER)

# --- existing behaviour, unchanged ------------------------------------------
mk clean;   expect_pass "$F/clean" "a clean tree"
mk small;   printf 'x %s\n' "$REAL" > "$F/small/a.adoc"; git -C "$F/small" add -A
expect_fail "$F/small" "one real token in a small file"
mk meta;    printf 'Replace every %s value.\n' "$META" > "$F/meta/a.adoc"; git -C "$F/meta" add -A
expect_pass "$F/meta" "a metasyntactic token is prose, not a leak"

# --- the SIGPIPE hole: many real tokens, repeated runs (it is a race) ---------
mk big600;  repeat "$REAL" 600   > "$F/big600/a.adoc";  git -C "$F/big600" add -A
expect_fail "$F/big600" "600 real tokens (the race is live here)" 8
mk big2k;   repeat "$REAL" 2000  > "$F/big2k/a.adoc";   git -C "$F/big2k" add -A
expect_fail "$F/big2k" "2000 real tokens" 5
mk big30k;  repeat "$REAL" 30000 > "$F/big30k/a.adoc";  git -C "$F/big30k" add -A
expect_fail "$F/big30k" "30000 real tokens (450 KB)" 3

# --- the fix must not turn the early-exit into a false positive ---------------
mk metabig; repeat "$META" 30000 > "$F/metabig/a.adoc"; git -C "$F/metabig" add -A
expect_pass "$F/metabig" "30000 metasyntactic tokens are still prose"
mk metatail; { repeat "$META" 30000; printf '%s\n' "$REAL"; } > "$F/metatail/a.adoc"; git -C "$F/metatail" add -A
expect_fail "$F/metatail" "one real token after 30000 metasyntactic ones" 3

# --- the same fixtures outside a git work tree (the grep -r branch) -----------
rm -rf "$F/plain"; mkdir -p "$F/plain"; repeat "$REAL" 30000 > "$F/plain/a.adoc"
expect_fail "$F/plain" "30000 real tokens in a tree that is not a git work tree" 3

echo "PASS: check_no_placeholders_test"
