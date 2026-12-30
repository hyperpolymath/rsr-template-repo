#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# check-manifest-ratchet.sh BASE — fail if a proof that BASE lists is no longer
# listed here.
#
# check-proofs.sh checks what verification/proofs/<prover>/MANIFEST lists, so an
# emptied MANIFEST, or one missing a line, passes it: there is nothing left to
# fail. This compares each MANIFEST with the one at BASE (the commit on the main
# branch that this work started from). Every entry listed there must still be
# listed, and a gated entry must still be gated. A moved proof passes if the
# same content is gated at a path BASE did not list. There is no other way past:
# removing a proof on purpose needs the owner's decision on the red check.
#
# Exit: 0 = nothing listed at BASE is gone; 1 = something is, or BASE cannot be
# read (a ratchet with no baseline must not report success); 2 = misuse.

set -euo pipefail

[[ $# -eq 1 ]] || { echo "usage: $(basename "$0") <base-commit>" >&2; exit 2; }
cd "$(dirname "${BASH_SOURCE[0]}")/.."
if ! base="$(git rev-parse --verify --quiet "$1^{commit}")"; then
  echo "FAIL: cannot read the base commit '$1'." >&2
  exit 1
fi

# entries: MANIFEST text on stdin -> "path<TAB>status", one per listed module.
entries() {
  awk -F'|' '
    /^[[:space:]]*(#|$)/ { next }
    {
      root = $1; rel = $2; status = $3
      sub(/\/+$/, "", root); sub(/^\.\//, "", root)
      if (rel != "") print root "/" rel "\t" status
    }'
}

fails=0
total=0
for prover in idris2 lean4 agda coq; do
  manifest="verification/proofs/$prover/MANIFEST"
  # No MANIFEST at BASE: nothing was listed, so nothing can disappear.
  listed_at_base="$(git ls-tree --name-only "$base" -- "$manifest")"
  [[ -n "$listed_at_base" ]] || continue
  old_text="$(git show "$base:$manifest")"
  old="$(entries <<<"$old_text")"
  new=""
  if [[ -f "$manifest" ]]; then new="$(entries <"$manifest")"; fi
  while IFS=$'\t' read -r path status; do
    [[ -n "$path" ]] || continue
    total=$((total + 1))
    now="$(awk -F'\t' -v p="$path" '$1 == p { print $2 }' <<<"$new")"
    if [[ "$now" == gated || ( -n "$now" && "$status" != gated ) ]]; then continue; fi
    if [[ -n "$now" ]]; then
      echo "FAIL: $path was gated in $manifest and is now '$now'."
      fails=$((fails + 1))
      continue
    fi
    # Moved? The same content, gated at a path BASE did not list.
    moved=""
    blob="$(git rev-parse --verify --quiet "$base:$path" || true)"
    if [[ -n "$blob" ]]; then
      while IFS=$'\t' read -r cand cand_status; do
        [[ "$cand_status" == gated && -f "$cand" ]] || continue
        if awk -F'\t' -v p="$cand" '$1 == p { f = 1 } END { exit !f }' <<<"$old"; then continue; fi
        if [[ "$(git hash-object -- "$cand")" == "$blob" ]]; then moved="$cand"; break; fi
      done <<<"$new"
    fi
    if [[ -n "$moved" ]]; then
      echo "  moved: $path -> $moved"
    else
      echo "FAIL: $path was listed in $manifest and is not now."
      fails=$((fails + 1))
    fi
  done <<<"$old"
done

if [[ "$fails" -gt 0 ]]; then
  echo "RESULT: FAIL ($fails of $total listed proof(s) lost since ${base:0:12})"
  exit 1
fi
echo "RESULT: PASS -- all $total proof(s) listed at ${base:0:12} are still listed"
