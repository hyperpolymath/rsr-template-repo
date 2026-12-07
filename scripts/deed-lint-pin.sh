#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# deed-lint-pin.sh — print the path of a PINNED copy of canon's deed_lint.js, or fail.
#
# `just quality` reads its declarations (:archetype "docs", the workspaces clause) through
# canon's deed parser (deed_lint.js --ast-json, deed.abnf v2.0.0), so a declaration is whatever
# the grammar says it is, never what a grep finds. A parser that can be swapped is no gate, so the
# linter is pinned by SHA-256. Candidates, in order:
#   1. $DEED_LINT                      (an explicit path)
#   2. $STANDARDS_DIR/1-formats/deed/tools/deed_lint.js   (default STANDARDS_DIR: ../standards,
#                                      as .github/hooks/validate-deed.sh finds it)
#   3. the pinned standards commit, fetched over HTTPS     (skipped when DEED_LINT_FETCH=0)
# A candidate whose SHA-256 is not the pin is REFUSED (never run), and the next is tried. If none
# verifies, this exits non-zero and says why: callers fail closed, they do not degrade.
#
# The pin is the same commit and hash scripts/ci-gate-drift.sh uses (one deed_lint pin per repo;
# bump both together). Bumping: set LINT_SHA to the standards commit and LINT_SHA256 to the
# file's hash, after reading what changed.
#
# Usage: bash scripts/deed-lint-pin.sh      prints the verified path on stdout
# Exit:  0 verified | 1 no candidate verified (stderr names each cause)
set -uo pipefail

LINT_RAW="https://raw.githubusercontent.com/metadatastician/standards"
LINT_SHA="d50d391cc093d4f16b2d3e533de87268cf6bd2d6"
LINT_PATH="1-formats/deed/tools/deed_lint.js"
LINT_SHA256="503f5348c008f813bfae7ab868f7cb6a60bd9fbed3e0a7ba6fd092cdb53c07b1"

sha256_of() {
    local f="$1"
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$f" | cut -d' ' -f1
    elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$f" | cut -d' ' -f1
    else echo ""; fi
}

# verify FILE LABEL — print FILE and succeed if it is the pinned linter.
verify() {
    local f="$1" label="$2" got
    [[ -f "$f" ]] || { echo "deed_lint: ${label}: no such file: ${f}" >&2; return 1; }
    got="$(sha256_of "$f")"
    [[ -n "$got" ]] || { echo "deed_lint: sha256sum or shasum is required to verify the linter" >&2; return 1; }
    if [[ "$got" != "$LINT_SHA256" ]]; then
        echo "deed_lint: ${label} (${f}) has sha256 ${got}, not the pinned ${LINT_SHA256}; refusing to run it" >&2
        return 1
    fi
    printf '%s\n' "$f"
}

if [[ -n "${DEED_LINT:-}" ]]; then
    verify "$DEED_LINT" "DEED_LINT" && exit 0
fi
std="${STANDARDS_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." 2>/dev/null && pwd)/standards}/${LINT_PATH}"
if [[ -f "$std" ]]; then
    verify "$std" "the standards checkout" && exit 0
fi
if [[ "${DEED_LINT_FETCH:-1}" != 0 ]]; then
    if ! command -v curl >/dev/null 2>&1; then
        echo "deed_lint: curl is required to fetch the pinned linter (or set DEED_LINT / STANDARDS_DIR)" >&2
        exit 1
    fi
    tmp="$(mktemp -d)"
    if curl -fsS --max-time 60 -o "${tmp}/deed_lint.js" "${LINT_RAW}/${LINT_SHA}/${LINT_PATH}"; then
        verify "${tmp}/deed_lint.js" "the pinned standards commit ${LINT_SHA:0:7}" && exit 0
    else
        echo "deed_lint: could not fetch ${LINT_RAW}/${LINT_SHA}/${LINT_PATH}" >&2
    fi
else
    echo "deed_lint: fetching is disabled (DEED_LINT_FETCH=0) and no verified local copy was found" >&2
fi
echo "deed_lint: no pinned deed_lint.js is available; the declarations cannot be read, so nothing can be exempted" >&2
exit 1
