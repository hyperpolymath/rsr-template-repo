#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# retire-removed-proof-rows.sh FILE REMOVED... — in an AsciiDoc proof-record table
# (docs/status/PROOF-NEEDS.adoc, PROOF-STATUS.adoc), retire every row whose last
# cell names a path the mint removed.
#
# Why. An archetype's prune.txt removes template modules (the docs archetype
# removes the sample ABI proofs). The proof records the template ships carry one
# row per sample proof, with the file path in the last cell. Left alone, a minted
# repository would list obligations on files it does not have ("A row whose file
# does not exist in this repo is a defect, not an obligation": PROOF-NEEDS.adoc).
# Deleting the row would hide that the module existed; keeping it would claim it
# still does. So the row is kept and RETIRED: its status cell becomes `Retired`
# and its file cell says the module was removed at mint and declared. The file
# cell no longer names the deleted path (Hypatia's structural-drift rule flags a
# document that names a path the deed lists as removed), and nothing is claimed
# proven: a retired row is not a pass.
#
# A row is a table line `| a | b | ... | `path`` whose last cell is one backticked
# path. It is retired iff that path equals a removed path, or is under a removed
# directory (a removed entry ending in `/`, or any entry the path extends at a
# `/`). Every other line is copied byte for byte, so a repository whose prune
# removed none of the rows' files is untouched.
#
# Usage: retire-removed-proof-rows.sh FILE REMOVED...
# Output: the number of rows retired, on stdout. FILE is rewritten only when one was.
# Exit:  0 done (possibly nothing to retire) | 2 usage or unreadable file
set -euo pipefail

if [ "$#" -lt 2 ]; then echo "usage: retire-removed-proof-rows.sh FILE REMOVED..." >&2; exit 2; fi
file="$1"; shift
if [ ! -f "$file" ] || [ ! -r "$file" ]; then echo "retire-removed-proof-rows: cannot read $file" >&2; exit 2; fi

removed="$(printf '%s\n' "$@")"
tmp="$(mktemp "${file}.XXXXXX")"
trap 'rm -f -- "$tmp" "$tmp.count"' EXIT

REMOVED="$removed" awk '
  BEGIN { nr = split(ENVIRON["REMOVED"], R, "\n"); for (i = 1; i <= nr; i++) sub(/\/+$/, "", R[i]) }
  function under(p,   i) {
    for (i = 1; i <= nr; i++) if (R[i] != "" && (p == R[i] || index(p, R[i] "/") == 1)) return 1
    return 0
  }
  {
    line = $0
    if (line ~ /^\| / && match(line, / \| `[^`|]+`[ \t]*$/)) {
      cell = substr(line, RSTART + 4, RLENGTH - 4); sub(/`[ \t]*$/, "", cell)
      head = substr(line, 1, RSTART - 1)
      if (under(cell) && match(head, / \| [^|]*$/)) {
        # head ends in the status cell: replace it, and retire the file cell.
        print substr(head, 1, RSTART - 1) " | Retired | retired with the module (removed at mint, declared in (variant (paths :removed)))"
        retired++
        next
      }
    }
    print line
  }
  END { print retired + 0 > "/dev/stderr" }
' "$file" 2>"$tmp.count" >"$tmp"

count="$(cat "$tmp.count")"
if [ "$count" -gt 0 ]; then cat "$tmp" > "$file"; fi
printf '%s\n' "$count"
