#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# check-eclexiaiser-manifest.sh — validate the repository's eclexiaiser manifest, FAILING CLOSED.
#
# The manifest lives at .machine_readable/configs/eclexiaiser.toml (moved there by the root cleanup).
# The workflows that validate it (.github/workflows/eclexiaiser-validate.yml and job 5 of
# dogfood-gate.yml) and the dogfooding scorecards (dogfood-gate.yml, dogfood-summary.yml) all call this
# one script, so they cannot disagree about what "valid" or "absent" means. Until owner ruling
# 2026-12-08 they each tested a ROOT eclexiaiser.toml that no longer exists and passed vacuously.
#
# Outcomes (the status word is also written as `status=<word>` to $GITHUB_OUTPUT when it is set):
#   valid            the manifest exists and has [project], a non-empty name, and >= 1 [[functions]]   exit 0
#   invalid          the manifest exists and one of those is missing                                    exit 1
#   absent           no manifest, and the repo does not declare it removed                              exit 1
#   declared-removed no manifest, and the repo deed declares it removed in (variant (paths :removed …)),
#                    as a mint does when it prunes the manifest (scripts/prune-eclexiaiser-sources.sh):
#                    an explicit SKIP naming the declaration, never a pass                              exit 0
#   contradiction    the manifest exists AND the deed declares it removed                               exit 1
# A deed that cannot be found or read cannot declare anything, so a missing manifest with no readable
# deed is `absent`. The declaration is read with scripts/deed-field.sh, as scripts/interface-pruned.sh does.
#
# What the check covers is structural presence only (project, name, one function). Deep schema validation
# is eclexiaiser's own job.
#
# Usage: bash scripts/check-eclexiaiser-manifest.sh [REPO]            check REPO (default .); exit as above
#        bash scripts/check-eclexiaiser-manifest.sh --status [REPO]   print only the status word; exit 0
#                                                                     (for a scorecard that must not fail)
# Exit:  0 valid or declared-removed | 1 invalid, absent or contradiction | 2 usage
set -uo pipefail

status_only=0
if [[ "${1:-}" == --status ]]; then status_only=1; shift; fi
repo="${1:-.}"
[[ -d "$repo" ]] || { echo "usage: check-eclexiaiser-manifest.sh [--status] [REPO]" >&2; exit 2; }
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
rel=.machine_readable/configs/eclexiaiser.toml
manifest="$repo/$rel"

say() { [[ "$status_only" -eq 1 ]] || printf '%s\n' "$*"; }
fail() { [[ "$status_only" -eq 1 ]] || printf '%s\n' "$*" >&2; }
finish() { # STATUS EXIT
    if [[ "$status_only" -eq 1 ]]; then printf '%s\n' "$1"; exit 0; fi
    if [[ -n "${GITHUB_OUTPUT:-}" ]]; then printf 'status=%s\n' "$1" >> "$GITHUB_OUTPUT"; fi
    exit "$2"
}

# declared_removed — 0 iff the repo deed lists $rel in (variant (paths :removed …)).
declared_removed() {
    local deed removed
    deed="$(bash "$here/deed-field.sh" --find "$repo" 2>/dev/null)" || return 1
    [[ -n "$deed" ]] || return 1
    removed="$(bash "$here/deed-field.sh" --list "$deed" variant/paths removed 2>/dev/null)" || return 1
    DECLARED_IN="$deed"
    grep -Fxq -- "$rel" <<< "$removed"
}
DECLARED_IN=""

if [[ -f "$manifest" ]]; then
    if declared_removed; then
        fail "::error file=$rel::$rel exists, but ${DECLARED_IN##*/} declares it removed in (variant (paths :removed)). Remove the file or the declaration."
        finish contradiction 1
    fi
    err=0
    grep -qE '^[[:space:]]*\[project\]' "$manifest" || { fail "::error file=$rel::[project] section is required"; err=1; }
    grep -qE '^[[:space:]]*name[[:space:]]*=[[:space:]]*"[^"]+"' "$manifest" || { fail "::error file=$rel::a non-empty name is required"; err=1; }
    grep -qE '^[[:space:]]*\[\[functions\]\]' "$manifest" || { fail "::error file=$rel::at least one [[functions]] entry is required"; err=1; }
    [[ "$err" -eq 0 ]] || finish invalid 1
    fns="$(grep -cE '^[[:space:]]*\[\[functions\]\]' "$manifest")"
    say "Valid: $rel structure present (${fns} function block(s))"
    finish valid 0
fi

if declared_removed; then
    say "SKIP: $rel is absent and ${DECLARED_IN##*/} declares it removed in (variant (paths :removed)); not applicable here (this is NOT a pass)"
    finish declared-removed 0
fi
fail "::error file=$rel::the eclexiaiser manifest is absent and this repository does not declare it removed. Add $rel (eclexiaiser init), or declare it in (variant (paths :removed)) of the repo deed."
finish absent 1
