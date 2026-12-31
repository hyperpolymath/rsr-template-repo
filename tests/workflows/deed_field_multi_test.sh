#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# deed_field_multi_test.sh — `deed-field.sh --multi` answers each query as the
# single-query modes answer it, under both mawk and gawk, and the reader's token
# rules (strings, comments, escapes, nesting) hold inside it.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DF="$REPO/scripts/deed-field.sh"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
TAB=$'\t'

for flavour in mawk gawk; do
    command -v "$flavour" >/dev/null 2>&1 || fail "$flavour is required (both awks are tested; not skipped)"
    mkdir -p "$WORK/awk-$flavour"
    ln -s "$(command -v "$flavour")" "$WORK/awk-$flavour/awk"
done

D="$WORK/x_chora.deed"
cat > "$D" <<'DEED'
; (rsr-profile :preset "from-a-comment")
(repo-deed
  :note "(rsr-profile :preset \"from-a-string\") ; not a comment"
  (canon :gates-sha256 "abc" ; "def"
    :flag #t :tagged #u5"github.com/o/r")
  (outer (inner :k "v"))
  (rsr-profile
    :preset "p"
    :capabilities ("a" "b;not-a-comment" ("nested") "back\\slash" "tab\there" "two
lines" "")
    :quoted '("q")
    :add ()
    :capabilities ("second-is-ignored"))
  (notes :capabilities ("not-this-one")))
DEED

# one <query> — the items --multi prints for one query, prefix removed
one() { local q="$1"; bash "$DF" --multi "$D" "$q" | sed "s/^1$TAB//"; }
# same <query> <args of the single-query call…>: --kv escaping undone by %b
same() {
    local q="$1" got want
    shift
    got="$(one "$q")"
    got="$(printf '%b' "$got")"
    want="$(bash "$DF" "$@" || true)"
    [[ "$got" = "$want" ]] || fail "$FL: $q gave [$got], the single mode gave [$want]"
}

for FL in mawk gawk; do
    PATH_BEFORE="$PATH"
    PATH="$WORK/awk-$FL:$PATH"
    same value:rsr-profile:preset "$D" rsr-profile preset
    same value:canon:gates-sha256 "$D" canon gates-sha256
    same value:canon:flag "$D" canon flag
    same value:canon:tagged "$D" canon tagged
    same value:outer/inner:k "$D" outer/inner k
    same list:rsr-profile:capabilities --list "$D" rsr-profile capabilities
    same list:rsr-profile:quoted --list "$D" rsr-profile quoted
    same list:rsr-profile:add --list "$D" rsr-profile add
    same value:rsr-profile:capabilities "$D" rsr-profile capabilities
    same list:rsr-profile:preset --list "$D" rsr-profile preset
    same value:rsr-profile:absent "$D" rsr-profile absent
    same value:absent:k "$D" absent k

    # Several queries in one pass, in query order; has: marks an existing clause.
    got="$(bash "$DF" --multi "$D" has:rsr-profile has:absent value:canon:gates-sha256 value:rsr-profile:preset)"
    [[ "$got" = "1$TAB"$'\n'"3${TAB}abc"$'\n'"4${TAB}p" ]] || fail "$FL: combined queries gave [$got]"
    # Escapes keep one item on one line.
    bash "$DF" --multi "$D" list:rsr-profile:capabilities > "$WORK/items"
    grep -qxF "1${TAB}two\\nlines" "$WORK/items" || fail "$FL: a line break was not escaped"
    grep -qxF "1${TAB}back\\\\slash" "$WORK/items" || fail "$FL: a backslash was not escaped"
    grep -qF 'second-is-ignored' "$WORK/items" && fail "$FL: a repeated key was read twice"
    # literal-* do not step over the quote of a quoted list; the plain kinds do.
    [[ "$(one list:rsr-profile:quoted)" = "q" ]] || fail "$FL: list: did not read the quoted list"
    [[ -z "$(one literal-list:rsr-profile:quoted)" ]] || fail "$FL: literal-list: read a quoted list"
    [[ "$(one literal-value:rsr-profile:quoted)" = "'" ]] || fail "$FL: literal-value: did not give the quote token"
    [[ "$(one literal-value:rsr-profile:preset)" = "p" ]] || fail "$FL: literal-value: changed a plain value"
    PATH="$PATH_BEFORE"
done

rc() { local r=0; bash "$DF" "$@" >/dev/null 2>&1 || r=$?; echo "$r"; }
[[ "$(rc --multi "$D")" = 2 ]] || fail "no query must exit 2"
[[ "$(rc --multi "$WORK/absent.deed" has:canon)" = 2 ]] || fail "unreadable deed must exit 2"
printf '; nothing\n' > "$WORK/empty.deed"
[[ "$(rc --multi "$WORK/empty.deed" has:canon)" = 1 ]] || fail "a deed with no root form must exit 1"
printf '(repo-deed (canon :v "1") (rsr-profile :preset "p"\n' > "$WORK/open.deed"
got="$(bash "$DF" --multi "$WORK/open.deed" has:rsr-profile value:rsr-profile:preset)"
[[ -z "$got" ]] || fail "a clause that never closes was answered: [$got]"

echo "PASS: deed-field.sh --multi matches the single-query modes under mawk and gawk"
