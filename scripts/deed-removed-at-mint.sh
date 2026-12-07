#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# deed-removed-at-mint.sh — print the :path of every (document …) in a deed's
# (documents …) registry that is marked `:removed-at-mint #t`, one per line.
#
# Those pages exist in the template and must not exist in a minted repo. The
# mint (build/just/repo-init.just) deletes them itself and then regenerates
# docs/architecture/REPOSITORY-MAP.adoc, so a fresh mint is never stale
# (consent-aware-inspector#1: the mint told the user to `rm` one by hand, which
# changed the map, and estate-rules failed on the first PR). It reads the deed;
# it never writes anything and never deletes.
#
# A path that is absolute or climbs out of the tree (`..`) is refused
# (exit 1): the registry is data, and the caller deletes what this prints.
#
# Usage: deed-removed-at-mint.sh DEED
# Exit:  0 listed (possibly nothing); 1 unreadable deed or unsafe path.
set -euo pipefail

if [ "$#" -eq 1 ] && [ -f "$1" ]; then :; else { echo "usage: deed-removed-at-mint.sh DEED" >&2; exit 1; }; fi

# Same (document …) walk as scripts/check-internal-links.sh: a form is read
# whole (strings blanked before parentheses are counted), comments skipped.
paths="$(awk '
  function flush(   path) {
    path = ""
    if (match(buf, /:path "[^"]*"/)) path = substr(buf, RSTART + 7, RLENGTH - 8)
    if (buf ~ /:removed-at-mint #t/) print path
  }
  /^[[:space:]]*;/ { next }
  {
    line = $0
    if (!inside && line ~ /^[[:space:]]*\(document([[:space:]]|$)/) { inside = 1; depth = 0; buf = "" }
    if (inside) {
      buf = buf " " line
      t = line; gsub(/"[^"]*"/, "", t)
      n = gsub(/\(/, "(", t); m = gsub(/\)/, ")", t)
      depth += n - m
      if (depth <= 0) { flush(); inside = 0 }
    }
  }' "$1")"

while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in
        /*|..|../*|*/..|*/../*)
            echo "deed-removed-at-mint: refusing unsafe path '$p' in $1" >&2; exit 1 ;;
    esac
    printf '%s\n' "$p"
done <<<"$paths"
