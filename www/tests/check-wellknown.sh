#!/usr/bin/env bash
# SPDX-License-Identifier: CC-BY-SA-4.0
#
# check-wellknown.sh — validate the canonical www/.well-known/ contents.
# Tolerates unminted {{TOKEN}} placeholders (this suite runs in the template
# itself as well as in minted repos).

set -uo pipefail
WWW="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WK="$WWW/.well-known"
FAIL=0
bad() { echo "WELLKNOWN FAIL: $*" >&2; FAIL=1; }
ok()  { echo "ok: $*"; }

for f in security.txt ai.txt humans.txt; do
    if [ -f "$WK/$f" ]; then ok "$f present"; else bad "$f missing from www/.well-known/"; fi
done

# RFC 9116: Contact and Expires are required fields.
if [ -f "$WK/security.txt" ]; then
    if grep -q '^Contact:' "$WK/security.txt"; then ok "security.txt has Contact"; else bad "security.txt missing Contact"; fi
    if grep -q '^Expires:' "$WK/security.txt"; then
        EXP=$(grep '^Expires:' "$WK/security.txt" | head -1 | cut -d: -f2- | tr -d ' ')
        case "$EXP" in
            *'{{'*) ok "security.txt Expires carries a mint placeholder (pre-mint)" ;;
            *)
                if date -d "$EXP" >/dev/null 2>&1; then
                    DAYS=$(( ($(date -d "$EXP" +%s) - $(date +%s)) / 86400 ))
                    if [ "$DAYS" -ge 0 ]; then ok "security.txt Expires valid ($DAYS days)"; else bad "security.txt EXPIRED"; fi
                else
                    bad "security.txt Expires is not a parseable timestamp: $EXP"
                fi ;;
        esac
    else
        bad "security.txt missing Expires"
    fi
fi

# ai.txt: the stance lines the estate's ai.txt convention requires.
if [ -f "$WK/ai.txt" ]; then
    if grep -q '^User-Agent:' "$WK/ai.txt"; then ok "ai.txt has User-Agent"; else bad "ai.txt missing User-Agent"; fi
    if grep -q '^Disallow-Training:' "$WK/ai.txt"; then ok "ai.txt has Disallow-Training"; else bad "ai.txt missing Disallow-Training"; fi
fi

# humans.txt: humanstxt.org section markers.
if [ -f "$WK/humans.txt" ]; then
    if grep -q '/\* TEAM \*/' "$WK/humans.txt"; then ok "humans.txt has TEAM"; else bad "humans.txt missing TEAM section"; fi
    if grep -q '/\* SITE \*/' "$WK/humans.txt"; then ok "humans.txt has SITE"; else bad "humans.txt missing SITE section"; fi
fi

# Migration window: a repository-root .well-known/ alongside the bundle is
# legacy; warn (do not fail) — scripts/migrate-wellknown-to-www.sh resolves it.
if [ -d "$WWW/../.well-known" ]; then
    echo "WELLKNOWN WARN: legacy root .well-known/ still present — run scripts/migrate-wellknown-to-www.sh" >&2
fi

exit "$FAIL"
