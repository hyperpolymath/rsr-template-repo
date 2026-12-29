#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell <j.d.a.jewell@open.ac.uk>
#
# first-run-mint.sh — the hook that mints a repository created from the
# template before its identity gates can fail closed on the template's own
# deed. Called by .github/workflows/first-run-mint.yml on push to main.
#
# Usage: first-run-mint.sh [decide | mint | publish]
#   decide   say whether this repository needs minting; with GITHUB_OUTPUT set,
#            also write mint=true or mint=false. Writes nothing else.
#   mint     decide, then mint the work tree when it is needed (the default).
#   publish  commit the minted tree and push it to $REF (default main).
#
# Decision, from the deed against owner/repo (letter case ignored, because
# GitHub treats two names that differ only in case as the same repository):
#   canonical-name and (identity :owner) both match
#                       -> already minted (or the template itself): no-op,
#                          exit 0, so the hook is idempotent. A deed with no
#                          :owner is judged on its name alone, as
#                          check-identity-matches-repo.sh does.
#   they differ, and the deed records (mint-answers)
#                       -> a minted repository that was renamed or moved, or a
#                          copy of one. NOT minted here: a second mint would
#                          give it a new :repo-uuid and could replace its
#                          author. A warning says what to do by hand, and the
#                          identity gate stays red until it is done.
#   they differ, and there is no (mint-answers)
#                       -> unminted child: run the existing non-interactive
#                          mint (`just repo-init`) with answers derived from
#                          the repository identity, never invented beyond it.
#   anything unknown    -> fail closed, write nothing: no/multiple
#                          *_chora.deed, no canonical-name, or a malformed
#                          GITHUB_REPOSITORY.
# The workflow never runs this in a fork, or in a repository marked as a
# template: both carry the template's deed on purpose.
#
# Answers: OWNER/REPO from GITHUB_REPOSITORY; PROJECT_NAME is the slug
# title-cased; AUTHOR defaults to the owner login and AUTHOR_EMAIL to the
# owner's GitHub noreply address, both overridable by the repository
# variables RSR_AUTHOR / RSR_AUTHOR_EMAIL (the workflow passes them through).
# PROJECT_DESCRIPTION comes from the repository description when set.
# The mint itself (placeholder substitution, deed filename and :repo-uuid,
# CODEOWNERS, docs/MAINTAINERS.adoc) is repo-init's, unchanged; this script
# only decides, supplies answers, and verifies the result by name.
#
# Publishing. GitHub refuses a push from a workflow's own token when it changes
# a workflow file, and no `permissions:` entry lifts that. So the mint must
# leave .github/workflows/ alone; publish refuses by name if it did not
# (tests/workflows/gate_files_mint_neutral_test.sh holds it at the source).
# Where main accepts no direct push (a ruleset that wants a pull request or
# signed commits), the mint goes to the branch first-run-mint and the job fails
# with the link that opens the pull request. It is never forced.
set -euo pipefail

die() { echo "first-run-mint: $*" >&2; exit 1; }
same() { [ "${1,,}" = "${2,,}" ]; }

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mode="${1:-mint}"
case "$mode" in decide|mint|publish) ;; *) die "usage: first-run-mint.sh [decide | mint | publish]" ;; esac
[ "$#" -le 1 ] || die "usage: first-run-mint.sh [decide | mint | publish]"

slug="${GITHUB_REPOSITORY:-}"
[[ "$slug" =~ ^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9._-]+$ ]] \
    || die "GITHUB_REPOSITORY '${slug}' is not owner/repo; refusing to guess identity"
OWNER="${slug%%/*}"
REPO="${slug#*/}"
case "$REPO" in .|..) die "repository name '${REPO}' is not a name" ;; esac

# ── publish ────────────────────────────────────────────────────────────────
if [ "$mode" = publish ]; then
    REF="${REF:-main}"
    MINT_BRANCH=first-run-mint
    git config user.name "github-actions[bot]"
    git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
    git add -A
    if git diff --cached --quiet; then
        die "mint reported success but changed nothing"
    fi
    touched="$(git diff --cached --name-only --no-renames -- .github/workflows)"
    [ -z "$touched" ] \
        || die "the mint changed workflow files, which a workflow's own token may not push: ${touched//$'\n'/, }"
    git commit -q -m "chore(mint): instantiate template identity for ${slug}"
    if git push origin "HEAD:refs/heads/${REF}"; then
        echo "first-run-mint: pushed the mint to ${REF}."
        exit 0
    fi
    # The branch may be left from an earlier run: never overwrite it.
    git push origin "HEAD:refs/heads/${MINT_BRANCH}" \
        || die "${REF} refused the mint, and so did ${MINT_BRANCH} (it may already exist: open its pull request, or delete it and re-run)"
    die "${REF} does not accept a direct push. The mint is on the branch ${MINT_BRANCH}; open its pull request: https://github.com/${slug}/compare/${REF}...${MINT_BRANCH}?expand=1"
fi

# ── decide ─────────────────────────────────────────────────────────────────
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

rc=0
deed_owner="$(bash "$HERE/deed-field.sh" "$deed" identity owner)" || rc=$?
[ "$rc" -le 1 ] || die "cannot read (identity :owner) from ${deed}"
answers=0
bash "$HERE/deed-field.sh" --has "$deed" mint-answers || answers=$?
[ "$answers" -le 1 ] || die "cannot read ${deed}"
was="${deed_owner:+${deed_owner}/}${canonical}"

decided() { # decided true|false
    if [ "$mode" = decide ] && [ -n "${GITHUB_OUTPUT:-}" ]; then echo "mint=$1" >> "$GITHUB_OUTPUT"; fi
}
if same "$canonical" "$REPO" && { [ -z "$deed_owner" ] || same "$deed_owner" "$OWNER"; }; then
    echo "first-run-mint: deed identity is ${was}; already minted, no-op."
    decided false
    exit 0
fi
if [ "$answers" -eq 0 ]; then
    echo "::warning::first-run-mint: ${was} is already minted, but this repository is ${slug}. Not minting it again: that would replace its identity. If it was renamed, add the old name to (lineage :previous-names) in ${deed} and update the names; if it is a new repository made from a minted one, run 'just repo-init' by hand."
    decided false
    exit 0
fi

echo "first-run-mint: deed says ${was}, repository is ${slug}; unminted."
decided true
[ "$mode" = mint ] || exit 0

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
bash "$HERE/check-identity-matches-repo.sh" "$new_deed" . \
    || die "the minted deed does not name ${slug} (findings above)"
for f in .github/CODEOWNERS docs/MAINTAINERS.adoc; do
    [ -f "$f" ] || die "mint left no ${f}"
    if grep -qE '\{\{(OWNER|REPO|AUTHOR)\}\}' "$f"; then
        die "mint left identity placeholders in ${f}"
    fi
done
grep -q "@${OWNER}" .github/CODEOWNERS \
    || die "CODEOWNERS does not name @${OWNER}"

echo "first-run-mint: minted ${slug} (deed ${new_deed})."
