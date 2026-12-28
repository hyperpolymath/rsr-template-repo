#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# survey_staleness_test.sh — scripts/survey-template-staleness.sh and
# scripts/infer-template-pin.sh on a tiny forge built here, with counts known
# in advance. Network-free: the "forge" is a directory of repositories.
#
#   template history   c1: a=v1 b=v1 c=v1 | c2: a=v2 | c3: a=v3 b=v2        (HEAD = c3)
#   r1  a=v1 (stale)   b=v2 (current)  c=v1 (current: c never changed)   own file x
#   r2  a=v3 (current) b=EDIT (diverged) c=v1 (current)                   a deed with a recorded pin
#   r3  does not exist (counted as failed, not in the denominator)
#   expected, universe=head:  universe 6, current 4, stale 1, diverged 1
# Usage: bash tests/workflows/survey_staleness_test.sh
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "PASS: $*"; }
g() { git -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"; }
mkrepo() { rm -rf "$1"; mkdir -p "$1"; g -C "$1" init -q -b main; }

T="$work/template"; mkrepo "$T"
put() { mkdir -p "$(dirname "$T/$1")"; printf '%s\n' "$2" > "$T/$1"; }
put a v1; put b v1; put c v1; g -C "$T" add -A; g -C "$T" commit -q -m c1; C1=$(g -C "$T" rev-parse HEAD)
put a v2; g -C "$T" add -A; g -C "$T" commit -q -m c2
put a v3; put b v2; g -C "$T" add -A; g -C "$T" commit -q -m c3

F="$work/forge/o"; mkdir -p "$F"
mkchild() { # NAME a b c [extra-file content]
    local d="$F/$1.git"; mkrepo "$d"
    printf '%s\n' "$2" > "$d/a"; printf '%s\n' "$3" > "$d/b"; printf '%s\n' "$4" > "$d/c"
    [ -z "${5:-}" ] || printf '%s\n' "$6" > "$d/$5"
    g -C "$d" add -A; g -C "$d" commit -q -m init
}
mkchild r1 v1 v2 v1 x "own"
mkchild r2 v3 EDIT v1 r2_chora.deed "(repo-deed
  (provenance
    :template-repo \"o/template\"
    :template-commit \"$C1\")
  (mint-answers :schema-version \"1\"))"

mkchild r4 v1 v2 v1 r4_chora.deed "(repo-deed
  (provenance
    :template-commit \"$C1\")
  (mint-answers :schema-version \"1\"))"

out=$(bash "$repo/scripts/survey-template-staleness.sh" --template "$T" --ref main --forge "file://$work/forge" --jobs 2 --out "$work/out" o/r1 o/r2 o/r3 2>&1) \
    || { echo "$out" >&2; fail "the survey failed"; }
want() { grep -qE "$1" <<<"$out" || { echo "$out" >&2; fail "expected: $1"; }; }
want 'repositories surveyed +2 +\(failed/unreachable: 1'
want 'files at shared paths +6$'
want 'equal template HEAD +4$'
want 'equal an older one +1 '
want 'equal no version +1$'
pass "survey: universe 6 = current 4 + stale 1 + diverged 1; the missing repo is failed, not in the denominator"
[ "$(awk -F'\t' '$1=="o/r1" {print $4}' "$work/out/per-repo.tsv")" = 1 ] || fail "r1 should have one stale file"
[ "$(cut -f2,3 "$work/out/stale-files.tsv" | tr '\t' ' ')" = "a $(g -C "$T" rev-parse "$C1:a")" ] || fail "the stale file is not a@v1's blob"
awk -F'\t' '$1=="o/r2" { exit !($6=="yes" && $7=="'"$C1"'") }' "$work/out/per-repo.tsv" || fail "r2's recorded mint-answers and pin were not read"
awk -F'\t' '$1=="o/r1" { exit !($6=="none") }' "$work/out/per-repo.tsv" || fail "r1 has no deed and should read none"
pass "survey: the stale file is exactly a@v1; the deed's pin and (mint-answers) are read from a partial clone"
out2=$(bash "$repo/scripts/survey-template-staleness.sh" --template "$T" --ref main --forge "file://$work/forge" --jobs 1 o/r1 o/r2 o/r3 2>&1)
[ "$(grep -E '^(files|  equal)' <<<"$out")" = "$(grep -E '^(files|  equal)' <<<"$out2")" ] || fail "a second run gave other numbers"
pass "survey: a second run (other job count) gives the same numbers"
# the narrowed basis: files equal to the template AT THE REPO'S OWN PIN (c1), not HEAD
op=$(bash "$repo/scripts/survey-template-staleness.sh" --template "$T" --ref main --forge "file://$work/forge" --own-pin recorded --out "$work/own" o/r1 o/r2 o/r4 2>&1) || { echo "$op" >&2; fail "the own-pin survey failed"; }
awk -F'\t' '$1=="o/r4" { exit !($2=="recorded" && $4==1 && $5==1) }' "$work/own/own-pin.tsv" || { cat "$work/own/own-pin.tsv" >&2; fail "r4 (pin c1, a=v1) should have one file equal to its own pin and not HEAD"; }
awk -F'\t' '$1=="o/r2" { exit !($2=="recorded" && $4==0) }' "$work/own/own-pin.tsv" || fail "r2 (a at HEAD) should have none"
awk -F'\t' '$1=="o/r1" { exit !($2=="none" && $4==0) }' "$work/own/own-pin.tsv" || fail "r1 records no pin and --own-pin recorded must not infer one"
grep -q "equal the template at their own pin, not HEAD: 1" <<<"$op" || { echo "$op" >&2; fail "the summary line is wrong"; }
pass "survey --own-pin recorded: only files equal to the template at the repo's OWN recorded pin count; no pin is invented"
# the 'ever' universe adds files at since-deleted paths: delete c from the template and survey again
g -C "$T" rm -q c; g -C "$T" commit -q -m c4
e=$(bash "$repo/scripts/survey-template-staleness.sh" --template "$T" --ref main --universe ever --forge "file://$work/forge" o/r1 o/r2 2>&1)
if grep -qE 'files at shared paths +6$' <<<"$e" && grep -qE 'equal an older one +3 ' <<<"$e"; then
    :
else
    { echo "$e" >&2; fail "--universe ever should count the two files at deleted path c as older versions"; }
fi
h=$(bash "$repo/scripts/survey-template-staleness.sh" --template "$T" --ref main --forge "file://$work/forge" o/r1 o/r2 2>&1)
grep -qE 'files at shared paths +4$' <<<"$h" || { echo "$h" >&2; fail "--universe head should drop deleted path c"; }
pass "survey: --universe head ignores a since-deleted path; --universe ever counts files there as stale"

# ── infer-template-pin: unique on a child that is one commit's tree, ambiguous when files never changed ──
T2="$work/t2"; mkrepo "$T2"
for i in $(seq 1 60); do printf 'f%s v1\n' "$i" > "$T2/f$i"; done; g -C "$T2" add -A; g -C "$T2" commit -q -m base
for i in $(seq 1 5); do printf 'f%s v2\n' "$i" > "$T2/f$i"; done; g -C "$T2" add -A; g -C "$T2" commit -q -m second; S=$(g -C "$T2" rev-parse HEAD)
for i in $(seq 6 10); do printf 'f%s v2\n' "$i" > "$T2/f$i"; done; g -C "$T2" add -A; g -C "$T2" commit -q -m third
CH="$work/child2"; mkrepo "$CH"; git -C "$T2" archive "$S" | tar -x -C "$CH"; g -C "$CH" add -A; g -C "$CH" commit -q -m init
r=$(bash "$repo/scripts/infer-template-pin.sh" --template "$T2" --child "$CH" --top 3)
if grep -q "^VERDICT unique" <<<"$r" && [ "$(sed -n 1p <<<"$r" | cut -f2)" = "$S" ]; then :; else { echo "$r" >&2; fail "the child is commit 'second''s tree: it should be named, uniquely"; }; fi
pass "infer: a child equal to one commit's tree is named, with a unique verdict"
CH2="$work/child3"; mkrepo "$CH2"; printf 'f30 v1\n' > "$CH2/f30"; g -C "$CH2" add -A; g -C "$CH2" commit -q -m init
r=$(bash "$repo/scripts/infer-template-pin.sh" --template "$T2" --child "$CH2" --top 3)
grep -q "^VERDICT ambiguous" <<<"$r" || { echo "$r" >&2; fail "a child whose one file never changed must be ambiguous"; }
pass "infer: a child whose files never changed is reported ambiguous, not guessed"

# ── --test-needs: children that still carry the template's own test inventory ──
# The mint renamed the heading, so blob identity misses these copies; the pass compares the content
# below the first heading. Fixture forge with partial-clone filtering on, as on a real forge, so the
# blob is fetched lazily. Template: v0 generic (no signature line), v1 and v2 carry it.
T3="$work/t3"; mkrepo "$T3"
SIG='| *Source modules* | 3 Idris2, 2 Zig, 1 Zig integration test template'
tn() { printf '%s\n' "$@"; }
tn '# TEST-NEEDS: tpl' '' 'nothing listed yet' > "$T3/TEST-NEEDS.md"; g -C "$T3" add -A; g -C "$T3" commit -q -m v0
tn '# TEST-NEEDS: tpl' '' "$SIG" > "$T3/TEST-NEEDS.md"; g -C "$T3" add -A; g -C "$T3" commit -q -m v1
g -C "$T3" rm -q TEST-NEEDS.md; mkdir -p "$T3/docs/status"
tn '// SPDX' '= TEST-NEEDS: tpl' '== CRG Grade: C' "$SIG" > "$T3/docs/status/TEST-NEEDS.adoc"; g -C "$T3" add -A; g -C "$T3" commit -q -m v2

mktn() { # NAME PATH LINE...
    local d="$F/$1.git" p="$2"; shift 2
    mkrepo "$d"; mkdir -p "$(dirname "$d/$p")"; printf '%s\n' "$@" > "$d/$p"
    g -C "$d" add -A; g -C "$d" commit -q -m init
    g -C "$d" config uploadpack.allowFilter true; g -C "$d" config uploadpack.allowAnySHA1InWant true
}
A=docs/status/TEST-NEEDS.adoc
mktn oldmd TEST-NEEDS.md '# TEST-NEEDS: oldmd' '' "$SIG"
mktn renamed $A '// SPDX' '= TEST-NEEDS: renamed' '== CRG Grade: C' "$SIG"
mktn crlf $A $'// SPDX\r' $'= TEST-NEEDS: crlf\r' $'== CRG Grade: C\r' "$SIG"$'\r'
mktn wrote $A '// SPDX' '= TEST-NEEDS: wrote' '== CRG Grade: C' "$SIG" 'our own gap'
mktn regraded $A '// SPDX' '= TEST-NEEDS: regraded' '== CRG Grade: B' "$SIG"
mktn stub $A '// SPDX' '= stub TEST-NEEDS' '_None recorded yet._'
mktn generic TEST-NEEDS.md '# TEST-NEEDS: generic' '' 'nothing listed yet'
mktn elsewhere notes/inventory.adoc '= x' "$SIG"
kids=(o/oldmd o/renamed o/crlf o/wrote o/regraded o/stub o/generic o/elsewhere)
tnrun() { bash "$repo/scripts/survey-template-staleness.sh" --template "$T3" --ref main --forge "file://$work/forge" "$@"; }

tout=$(tnrun --test-needs --out "$work/tn" "${kids[@]}" 2>&1) || { echo "$tout" >&2; fail "the --test-needs survey failed"; }
got=$(tail -n +2 "$work/tn/test-needs.tsv" | tr '\t' ' ' | sort)
expected=$(printf '%s\n' "o/crlf $A copy" "o/oldmd TEST-NEEDS.md copy" "o/regraded $A edited" "o/renamed $A copy" "o/wrote $A edited")
[ "$got" = "$expected" ] || { printf 'got:\n%s\nwanted:\n%s\n' "$got" "$expected" >&2; fail "test-needs.tsv is wrong"; }
grep -q 'template test inventory  copy 3, edited 2, unreadable 0   (in 5 repositories)' <<<"$tout" || { echo "$tout" >&2; fail "the inventory summary is wrong"; }
pass "survey --test-needs: renamed copies (old .md, CRLF) are 'copy', own writing is 'edited'; stub, generic and unrelated files are not listed"

# control: without the flag nothing is read or reported
pout=$(tnrun --out "$work/plain" "${kids[@]}" 2>&1) || { echo "$pout" >&2; fail "the plain survey failed"; }
if [ -e "$work/plain/test-needs.tsv" ] || grep -q 'test inventory' <<<"$pout"; then fail "without --test-needs the inventory pass ran"; fi
pass "control: without --test-needs no inventory table or line"

# control: a child file that cannot be fetched is reported unreadable, never dropped as clean
REAL_GIT="$(command -v git)"; mkdir -p "$work/shim"
printf '#!/bin/sh\ncase "$*" in *"cat-file blob HEAD:"*) exit 1 ;; esac\nexec "%s" "$@"\n' "$REAL_GIT" > "$work/shim/git"; chmod +x "$work/shim/git"
uout=$(PATH="$work/shim:$PATH" tnrun --test-needs o/renamed 2>&1) || { echo "$uout" >&2; fail "the unreadable run failed"; }
grep -q 'copy 0, edited 0, unreadable 1' <<<"$uout" || { echo "$uout" >&2; fail "an unfetchable file must be reported unreadable"; }
pass "control: an unfetchable TEST-NEEDS is 'unreadable', not silently clean"

# control: a template with no signature version cannot vouch for anything, so it refuses
if nout=$(bash "$repo/scripts/survey-template-staleness.sh" --template "$T" --ref main --forge "file://$work/forge" --test-needs o/renamed 2>&1); then
    echo "$nout" >&2; fail "a template without the signature must refuse, not report every repository clean"
fi
grep -q 'would report every repository clean' <<<"$nout" || { echo "$nout" >&2; fail "the refusal does not say why"; }
pass "control: --test-needs refuses a template that never carried the inventory"
echo "ALL PASS"
