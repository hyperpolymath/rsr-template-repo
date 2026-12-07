#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# deed_removed_at_mint_test.sh — scripts/deed-removed-at-mint.sh and its wiring.
#
# The mint deletes every document its deed marks `:removed-at-mint #t` and then
# regenerates the repository map, so a fresh mint is never stale
# (consent-aware-inspector#1: the mint said "rm PLACEHOLDERS.adoc", the map
# changed, estate-rules failed on the first PR). The end-to-end property is held
# by tests/e2e/use_template_mint_test.sh (f); this holds the reader, which
# decides WHAT the mint deletes, and the wiring that makes it do so:
#   1. only `#t` entries are listed; `#f`, absent and commented-out are not;
#   2. a multi-line (document …) is read whole, a ';' comment is ignored;
#   3. an absolute or `..` path is refused (the registry is data, the mint rm's it);
#   4. the template's own deed lists exactly the page the mint used to ask for;
#   5. repo-init calls the reader, deletes before the map is regenerated, and no
#      longer tells the user to remove the page by hand.
# Mint-time invariant for any form that emits a repo (Scaffoldia's emitter
# included): no generated file is left stale.
#
# Usage: bash tests/workflows/deed_removed_at_mint_test.sh
set -uo pipefail
repo=$(git rev-parse --show-toplevel)
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail=0
ok()  { printf '  PASS  %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1" >&2; fail=1; }
tool="$repo/scripts/deed-removed-at-mint.sh"

deed() { # deed FILE BODY...  — a minimal repo deed with the given (document …) forms
    local f="$1"; shift
    { printf '(repo-deed\n  :schema-version "1.0.0"\n  (documents\n'; printf '%s\n' "$@"; printf '  ))\n'; } > "$f"
}

# 1 + 2. #t listed; #f, absent and commented-out not; multi-line and comments read.
deed "$work/a.deed" \
 '    (document :id #u8"x" :role a :path "a/one.adoc" :removed-at-mint #t :note "gone")' \
 '    (document :id #u8"y" :role b :path "b/keep.adoc" :removed-at-mint #f :note "stays")' \
 '    (document :id #u8"z" :role c :path "c/keep.adoc" :note "stays")' \
 '    ; (document :id #u8"w" :role d :path "d/commented.adoc" :removed-at-mint #t)' \
 '    (document' \
 '      :id #u8"v"' \
 '      :role e' \
 '      :path "e/two.adoc"' \
 '      :removed-at-mint #t' \
 '      :note "a note with (parens) and a path-like \"quoted\" text")'
got=$(bash "$tool" "$work/a.deed" 2>&1); rc=$?
want=$'a/one.adoc\ne/two.adoc'
if [ "$rc" -eq 0 ] && [ "$got" = "$want" ]; then ok "lists exactly the :removed-at-mint #t paths, multi-line and comments handled"
else bad "expected [$want], got rc=$rc [$got]"; fi

# nothing marked: empty output, exit 0
deed "$work/none.deed" '    (document :id #u8"x" :role a :path "a.adoc" :note "n")'
got=$(bash "$tool" "$work/none.deed" 2>&1); rc=$?
if [ "$rc" -eq 0 ] && [ -z "$got" ]; then ok "a deed with nothing marked lists nothing"; else bad "expected empty, got rc=$rc [$got]"; fi

# 3. unsafe paths are refused
for p in '/etc/passwd' '../outside.adoc' 'a/../../b.adoc' 'a/..'; do
    deed "$work/u.deed" "    (document :id #u8\"x\" :role a :path \"$p\" :removed-at-mint #t :note \"n\")"
    out=$(bash "$tool" "$work/u.deed" 2>&1); rc=$?
    if [ "$rc" -eq 1 ] && grep -q 'unsafe path' <<<"$out"; then ok "refused unsafe path $p"; else bad "unsafe path $p: rc=$rc [$out]"; fi
done
# a missing deed is a usage error
bash "$tool" "$work/missing.deed" >/dev/null 2>&1; rc=$?
if [ "$rc" -eq 1 ]; then ok "a missing deed is refused"; else bad "a missing deed gave rc=$rc"; fi

# 4. the template's own deed: only meaningful in the template (a minted child
# keeps the registry entry, the page is gone, and the list is the same).
shopt -s nullglob; deeds=("$repo"/*_chora.deed); shopt -u nullglob
if [ "${#deeds[@]}" -eq 1 ]; then
    got=$(bash "$tool" "${deeds[0]}" 2>&1); rc=$?
    if [ "$rc" -eq 0 ] && [ "$got" = ".machine_readable/ai/PLACEHOLDERS.adoc" ]; then
        ok "the repo's own deed lists the page the mint used to ask the user to rm"
    else bad "the repo's own deed: rc=$rc [$got]"; fi
else
    bad "expected exactly one *_chora.deed at the root, found ${#deeds[@]}"
fi

# 5. wiring in the recipe
recipe="$repo/build/just/repo-init.just"
if grep -q 'deed-removed-at-mint\.sh' "$recipe" && ok "repo-init calls the reader"; then :; else bad "repo-init does not call deed-removed-at-mint.sh"; fi
rm_line=$(grep -n "rm -f -- \"\\\$_gone\"" "$recipe" | head -1 | cut -d: -f1)
map_line=$(grep -n 'gen-repo-map.sh --worktree' "$recipe" | head -1 | cut -d: -f1)
if [ -n "$rm_line" ] && [ -n "$map_line" ] && [ "$rm_line" -lt "$map_line" ]; then
    ok "the deletion (line $rm_line) precedes the map regeneration (line $map_line)"
else bad "the deletion must precede the map regeneration (rm: ${rm_line:-none}, map: ${map_line:-none})"; fi
if grep -nE 'echo +".*rm \.machine_readable/ai/PLACEHOLDERS\.adoc' "$recipe" >/dev/null; then
    bad "repo-init still tells the user to rm PLACEHOLDERS.adoc by hand"
else ok "repo-init no longer asks the user to rm a :removed-at-mint page"; fi

[ "$fail" -eq 0 ] && { echo "deed_removed_at_mint_test: all controls hold"; exit 0; }
echo "deed_removed_at_mint_test: failed" >&2; exit 1
