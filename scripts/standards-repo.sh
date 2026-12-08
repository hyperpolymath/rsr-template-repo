#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# standards-repo.sh — print the OWNER/REPO of the estate canon, from its one source:
# .machine_readable/standards-repo.txt (see the header there). Fails closed: a missing file, no value,
# more than one value, or a value that is not exactly OWNER/REPO is an error, never a default.
#
# Usage: bash scripts/standards-repo.sh [REPO_ROOT]     prints e.g. metadatastician/standards
# Exit:  0 printed | 1 the source is missing or malformed
set -uo pipefail
root="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
src="$root/.machine_readable/standards-repo.txt"
[[ -f "$src" ]] || { echo "standards-repo: $src is missing" >&2; exit 1; }
vals="$(sed -e 's/#.*//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$src" | grep -v '^$' || true)"
n="$(printf '%s' "$vals" | grep -c . || true)"
[[ "$n" -eq 1 ]] || { echo "standards-repo: $src must hold exactly one OWNER/REPO value, found $n" >&2; exit 1; }
[[ "$vals" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]*/[A-Za-z0-9][A-Za-z0-9_.-]*$ ]] \
    || { echo "standards-repo: '$vals' is not OWNER/REPO" >&2; exit 1; }
printf '%s\n' "$vals"
