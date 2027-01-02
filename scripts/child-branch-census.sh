#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# child-branch-census.sh — post-creation census for a repo instantiated
# from this template.
#
# Creation rule (approved 02/01/2027): instantiate only via the GitHub
# generate API / CLI with include_all_branches explicitly false, never
# the web form checkbox. This script is the catch-net for when that
# prevention fails: run it against the CHILD immediately after creation,
# before mint/population. The child must have its default branch only.
#
# Usage:
#   child-branch-census.sh OWNER/REPO [--delete-copies]
#
# Without --delete-copies: report only; exit 1 if any non-default
# branch exists, 0 if the child is default-branch-only.
# With --delete-copies: delete, in the child only, non-default branches
# whose names match a current head of the template repo (copied
# branches). Branches not matching a template head are reported and
# left alone. The default branch is never deleted. Refuses to run
# against the template repo itself.
#
# Auth: uses `gh api` when available, else curl with GH_TOKEN.
# Template repo override: RSR_TEMPLATE_REPO (default
# hyperpolymath/rsr-template-repo).

set -euo pipefail

TEMPLATE_REPO="${RSR_TEMPLATE_REPO:-hyperpolymath/rsr-template-repo}"
CHILD="${1:-}"
MODE="${2:-report}"

if [ -z "$CHILD" ] || ! printf '%s' "$CHILD" | grep -Eq '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$'; then
  echo "usage: $0 OWNER/REPO [--delete-copies]" >&2
  exit 2
fi
if [ "$CHILD" = "$TEMPLATE_REPO" ]; then
  echo "refusing: $CHILD is the template itself; copies are deleted in the child, never in the template" >&2
  exit 2
fi

api() { # api METHOD PATH
  if command -v gh >/dev/null 2>&1; then
    gh api -X "$1" "$2"
  elif [ -n "${GH_TOKEN:-}" ]; then
    curl -fsS -X "$1" -H "Authorization: Bearer $GH_TOKEN" \
      -H "Accept: application/vnd.github+json" "https://api.github.com$2"
  else
    echo "need gh CLI or GH_TOKEN" >&2; exit 2
  fi
}

branch_names() { # branch_names OWNER/REPO
  api GET "/repos/$1/branches?per_page=100" \
    | grep -o '"name": *"[^"]*"' | sed 's/.*: *"//; s/"$//'
}

DEFAULT_BRANCH="$(api GET "/repos/$CHILD" \
  | grep -o '"default_branch": *"[^"]*"' | head -1 | sed 's/.*: *"//; s/"$//')"
[ -n "$DEFAULT_BRANCH" ] || { echo "could not read default branch of $CHILD" >&2; exit 2; }

TEMPLATE_HEADS="$(branch_names "$TEMPLATE_REPO")"
EXTRA=0
while IFS= read -r branch; do
  [ -n "$branch" ] || continue
  [ "$branch" = "$DEFAULT_BRANCH" ] && continue
  EXTRA=1
  if printf '%s\n' "$TEMPLATE_HEADS" | grep -Fxq "$branch"; then
    if [ "$MODE" = "--delete-copies" ]; then
      api DELETE "/repos/$CHILD/git/refs/heads/$branch" >/dev/null
      echo "deleted copied branch in child: $branch"
    else
      echo "copied template branch in child: $branch (re-run with --delete-copies)"
    fi
  else
    echo "non-default branch in child, not a template copy, left alone: $branch"
  fi
done <<EOF
$(branch_names "$CHILD")
EOF

if [ "$EXTRA" -eq 0 ]; then
  echo "$CHILD: default-branch-only ($DEFAULT_BRANCH). Census clean."
  exit 0
fi
[ "$MODE" = "--delete-copies" ] && exit 0
exit 1
