#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# prune-eclexiaiser-sources.sh FILE — drop the [[functions]] entries of an eclexiaiser
# manifest whose `source` file does not exist, and delete the manifest if none remain.
#
# Why. The spine's .machine_readable/configs/eclexiaiser.toml budgets energy and carbon for
# two functions, both sourced from the Zig FFI (src/interface/ffi/build.zig and
# src/interface/ffi/src/main.zig). A mint that prunes the seam removes those files, and the
# manifest then names sources that do not exist (the owner's ruling 2026-12-07 asked whether
# that breaks anything: see the PR). The estate's own validator (scripts/check-eclexiaiser-manifest.sh,
# run by eclexiaiser-validate.yml and dogfood-gate.yml on .machine_readable/configs/eclexiaiser.toml)
# requires at least one [[functions]] entry, so a manifest with no entry left is invalid, not merely
# empty: it is removed, not kept hollow. A removed manifest is declared in (variant (paths :removed)),
# and that declaration is what lets the validator report "not applicable" instead of failing on an
# absent manifest.
#
# A function whose source exists is untouched; a manifest whose sources all exist is not
# rewritten (a mint that keeps the seam is byte-identical). Paths are relative to the
# directory the script runs in (the repository root).
#
# Usage: prune-eclexiaiser-sources.sh FILE
# Output (stdout): `kept` | `edited` | `removed`; on `removed`, nothing else is printed so the
#         caller declares FILE in (variant (paths :removed)).
# Exit:  0 done | 1 FILE unreadable or not an eclexiaiser manifest (no [[functions]]) | 2 usage
set -euo pipefail

if [ "$#" -ne 1 ]; then echo "usage: prune-eclexiaiser-sources.sh FILE" >&2; exit 2; fi
file="$1"
if [ ! -f "$file" ] || [ ! -r "$file" ]; then echo "prune-eclexiaiser-sources: cannot read $file" >&2; exit 1; fi
if ! grep -qE '^[[:space:]]*\[\[functions\]\]' "$file"; then echo "prune-eclexiaiser-sources: $file has no [[functions]] entry" >&2; exit 1; fi

tmp="$(mktemp "${file}.XXXXXX")"
trap 'rm -f -- "$tmp" "$tmp.n"' EXIT

# 1) Every `source = "..."` of a [[functions]] block, and which of them do not exist. The test is
#    done here, in bash, so a path read from the manifest never reaches a shell by way of awk.
sources="$(awk '
  /^[[:space:]]*\[\[functions\]\]/ { inblock = 1; next }
  /^[[:space:]]*\[/ { inblock = 0; next }
  inblock && match($0, /^[[:space:]]*source[[:space:]]*=[[:space:]]*"[^"]*"/) {
    s = $0; sub(/^[[:space:]]*source[[:space:]]*=[[:space:]]*"/, "", s); sub(/".*$/, "", s); print s
  }' "$file")"
missing=""
while IFS= read -r s; do
    if [ -n "$s" ] && [ ! -e "$s" ]; then missing="${missing}${s}"$'\n'; fi
done <<<"$sources"

# 2) Rewrite: a [[functions]] block (it runs to the next table header, or the end) is dropped
#    when its source is in the missing list.
MISSING="$missing" awk -v counts="$tmp.n" '
  BEGIN { n = split(ENVIRON["MISSING"], M, "\n"); for (i = 1; i <= n; i++) if (M[i] != "") gone_set[M[i]] = 1 }
  function flush() {
    if (inblock) { if (src != "" && (src in gone_set)) gone++; else { printf "%s", buf; kept++ } }
    inblock = 0; buf = ""; src = ""
  }
  /^[[:space:]]*\[\[functions\]\]/ { flush(); inblock = 1; buf = $0 "\n"; next }
  /^[[:space:]]*\[/ { flush(); print; next }
  inblock {
    buf = buf $0 "\n"
    if (match($0, /^[[:space:]]*source[[:space:]]*=[[:space:]]*"[^"]*"/)) {
      s = $0; sub(/^[[:space:]]*source[[:space:]]*=[[:space:]]*"/, "", s); sub(/".*$/, "", s); src = s
    }
    next
  }
  { print }
  END { flush(); print (gone + 0) > counts; print (kept + 0) >> counts }
' "$file" > "$tmp"

gone="$(sed -n 1p "$tmp.n")"
left="$(sed -n 2p "$tmp.n")"
if [ "$gone" = 0 ]; then echo kept; exit 0; fi
if [ "$left" = 0 ]; then rm -f -- "${file:?}"; echo removed; exit 0; fi
cat "$tmp" > "$file"
echo edited
