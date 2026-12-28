#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# first-run-mint.sh — the hook that mints a repository created from the
# template before its identity gates can fail closed on the template's own
# deed. Called by .github/workflows/first-run-mint.yml on push to main.
#
# Decision, from the deed alone:
#   canonical-name == repository name  -> already minted (or the template
#                                         itself): no-op, exit 0. This makes
#                                         the hook idempotent: the mint
#                                         commit it pushes re-triggers the
#                                         workflow, which then does nothing.
#   canonical-name != repository name  -> unminted child: run the existing
#                                         non-interactive mint
#                                         (`just repo-init`) with answers
#                                         derived from the repository
#                                         identity, never invented beyond it.
#   anything unknown                   -> fail closed, write nothing:
#                                         no/multiple *_chora.deed, no
#                                         canonical-name, or a malformed
#                                         GITHUB_REPOSITORY.
#
# Answers: OWNER/REPO from GITHUB_REPOSITORY; PROJECT_NAME is the slug
# title-cased; AUTHOR defaults to the owner login and AUTHOR_EMAIL to the
# owner's GitHub noreply address, both overridable by the repository
# variables RSR_AUTHOR / RSR_AUTHOR_EMAIL (the workflow passes them through).
# PROJECT_DESCRIPTION comes from the repository description when set.
# The mint itself (placeholder substitution, deed filename and :repo-uuid,
# CODEOWNERS, docs/MAINTAINERS.adoc) is repo-init's, unchanged; this script
# only decides, supplies answers, and verifies the result by name.
set -euo pipefail

die() { echo "first-run-mint: $*" >&2; exit 1; }

slug="${GITHUB_REPOSITORY:-}"
[[ "$slug" =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]+$ ]] \
    || die "GITHUB_REPOSITORY '${slug}' is not owner/repo; refusing to guess identity"
OWNER="${slug%%/*}"
REPO="${slug#*/}"
case "$REPO" in .|..) die "repository name '${REPO}' is not a name" ;; esac

shopt -s nullglob
deeds=(*_chora.deed)
shopt -u nullglob
[ "${#deeds[@]}" -eq 1 ] \
    || die "expected exactly one *_chora.deed, found ${#deeds[@]}; refusing to guess"
deed="${deeds[0]}"

canonical="$(sed -n -E 's/^[[:space:]]*:canonical-name[[:space:]]+"([^"]+)".*/\1/p' "$deed" | head -1)"
[ -n "$canonical" ] || die "$deed has no :canonical-name; refusing to guess"
[[ "$canonical" =~ ^[A-Za-z0-9._-]+$ ]] \
    || die ":canonical-name '${canonical}' is not a repository name; refusing"

if [ "$canonical" = "$REPO" ]; then
    echo "first-run-mint: deed canonical-name is ${REPO}; already minted, no-op."
    exit 0
fi

echo "first-run-mint: deed says ${canonical}, repository is ${slug}; minting."

# Title-case the slug for PROJECT_NAME: awesome-janus -> Awesome Janus.
PROJECT_NAME="$(printf '%s' "$REPO" | tr '_-' '  ' | awk '{for(i=1;i<=NF;i++){$i=toupper(substr($i,1,1)) substr($i,2)}}1')"
[ -n "$PROJECT_NAME" ] || die "could not derive a project name from '${REPO}'"

AUTHOR="${RSR_AUTHOR:-$OWNER}"
if [ -n "${RSR_AUTHOR_EMAIL:-}" ]; then
    AUTHOR_EMAIL="$RSR_AUTHOR_EMAIL"
elif [ -n "${GITHUB_REPOSITORY_OWNER_ID:-}" ]; then
    AUTHOR_EMAIL="${GITHUB_REPOSITORY_OWNER_ID}+${OWNER}@users.noreply.github.com"
else
    AUTHOR_EMAIL="${OWNER}@users.noreply.github.com"
fi

RSR_NON_INTERACTIVE=1 CONFIRM=Y \
PROJECT_NAME="$PROJECT_NAME" REPO="$REPO" OWNER="$OWNER" \
AUTHOR="$AUTHOR" AUTHOR_EMAIL="$AUTHOR_EMAIL" \
PROJECT_DESCRIPTION="${RSR_PROJECT_DESCRIPTION:-}" FORGE=github.com \
    just repo-init

# Verify by name: the mint either produced this repository's identity or the
# hook fails closed and nothing is committed by the workflow.
new_deed="${REPO}_chora.deed"
[ -f "$new_deed" ] || die "mint did not produce ${new_deed}"
new_canonical="$(sed -n -E 's/^[[:space:]]*:canonical-name[[:space:]]+"([^"]+)".*/\1/p' "$new_deed" | head -1)"
[ "$new_canonical" = "$REPO" ] \
    || die "minted deed canonical-name is '${new_canonical}', not '${REPO}'"
grep -q ':repo-uuid #uuid"' "$new_deed" \
    || die "minted deed has no :repo-uuid"
for f in .github/CODEOWNERS docs/MAINTAINERS.adoc; do
    [ -f "$f" ] || die "mint left no ${f}"
    if grep -qE '\{\{(OWNER|REPO|AUTHOR)\}\}' "$f"; then
        die "mint left identity placeholders in ${f}"
    fi
done
grep -q "@${OWNER}" .github/CODEOWNERS \
    || die "CODEOWNERS does not name @${OWNER}"

echo "first-run-mint: minted ${slug} (deed ${new_deed})."
