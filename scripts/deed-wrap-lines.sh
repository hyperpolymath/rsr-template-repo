#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# deed-wrap-lines.sh — keep deed lines under the 998-octet line limit.
#
# Reads a deed on stdin, writes it on stdout. A line longer than LIMIT octets
# (default 900, headroom under 998) is broken at spaces that sit OUTSIDE a
# double-quoted string, the continuation indented two past the line's own
# indent. A deed is an s-expression, so a break between list items changes
# nothing a parser sees; a space inside a string is never a break point.
# `just repo-init` and scripts/chain-mint.sh write the (variant (paths)) lists
# on one line each, which a mint with many added files pushed past the limit.
# A single token longer than LIMIT cannot be broken and is left as it is.
#
# Usage: bash scripts/deed-wrap-lines.sh [LIMIT] < deed > wrapped
set -euo pipefail
LC_ALL=C awk -v limit="${1:-900}" '
function emit(s) { print s }
{
    if (length($0) <= limit) { print; next }
    match($0, /^ */); ind = substr($0, 1, RLENGTH); pad = ind "  "
    line = ""; q = 0; n = length($0)
    for (i = 1; i <= n; i++) {
        c = substr($0, i, 1)
        if (q && c == "\\") { line = line c substr($0, i + 1, 1); i++; continue }
        if (c == "\"") q = !q
        if (!q && c == " " && length(line) >= limit - 60 && line !~ /^ *$/) {
            emit(line); line = pad; continue
        }
        line = line c
    }
    emit(line)
}'
