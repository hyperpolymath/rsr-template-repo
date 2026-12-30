#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# gate_files_mint_neutral_test.sh — the mint must leave gate files byte-identical.
#
# Why. the gate tamper guard (folded into CI / gate since suite #163) fails any pull request that touches a
# gate file until the OWNER applies `gate-change-approved`. ci-gate.yml carried
# a comment naming the template's own profile file; the self-name pass rewrote
# it, so every new repo's FIRST pull request touched a gate file and demanded
# the owner-only label (consent-aware-inspector#2). The fix is at the source:
# gate files name no repository (`<owner>/<repo>`). This test holds it twice:
#   1. The REAL self-name and self-owner rules (read from build/just/repo-init.just,
#      as self_name_pass_test.sh does) are run over every gate file; each must
#      come out byte-identical. Run for a first-generation and a second-
#      generation template identity, as a mint from a minted repo reaches them.
#   2. No gate file contains the template's name at all, so a future rule that
#      is not this sed cannot rewrite one either.
#   3. The self-name and self-owner rules leave EVERY file in .github/workflows/
#      as it is. The first-run mint hook pushes with the workflow's own token,
#      which GitHub never lets change a workflow file, so one rewritten line
#      there would stop every new repository minting itself. First generation
#      only: a mint from a minted repo is run by hand, with a person's rights.
# Negative control: the rules DO rewrite the pre-fix comment, so a pass is not
# vacuous. tests/e2e/use_template_mint_test.sh (g) holds the same end to end.
#
# The guard's own file list lives in proven-cicd-and-workflows (the suite's
# script), not here. .github/workflows/README.adoc names what is known:
# `.github/workflows/ci-gate*.yml` and `scripts/check-required-contexts.sh`.
# This test covers those shapes. If the suite protects more, add the path here.
#
# Mint-time invariant for any form that emits a repo (Scaffoldia's emitter
# included): no rewrite of gate files.
#
# Usage: bash tests/workflows/gate_files_mint_neutral_test.sh
# OWNER, REPO and TEMPLATE_* are read by the sourced recipe lines (file-wide).
# shellcheck disable=SC2034
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
recipe="$repo/build/just/repo-init.just"
fail=0
ok()  { printf '  PASS  %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1" >&2; fail=1; }

prov=$(grep -m1 -E "^ +SELF_PROV='" "$recipe") || { echo "FAIL: no SELF_PROV line in $recipe" >&2; exit 1; }
prog=$(grep -m1 -E '^ +SELF_NAME_SED="' "$recipe") || { echo "FAIL: no SELF_NAME_SED line in $recipe" >&2; exit 1; }
own=$(grep -m1 -E '^ +SELF_OWNER_SED="' "$recipe") || { echo "FAIL: no SELF_OWNER_SED line in $recipe" >&2; exit 1; }
sedrhs=$(grep -m1 -E '^ +sed_rhs\(\) ' "$recipe") || { echo "FAIL: no sed_rhs in $recipe" >&2; exit 1; }
rules=$(mktemp); work=$(mktemp -d)
trap 'rm -f "$rules"; rm -rf "$work"' EXIT
printf '%s\n%s\n%s\n%s\n' "$sedrhs" "$prov" "$prog" "$own" > "$rules"

# The gate files: the known shapes, wherever they exist in this tree.
gate=()
for f in .github/workflows/ci-gate*.yml scripts/check-required-contexts.sh; do
    [ -f "$repo/$f" ] && gate+=("$f")
done
[ "${#gate[@]}" -ge 3 ] || { echo "FAIL: found only ${#gate[@]} gate file(s); the globs matched too little" >&2; exit 1; }

run_generation() { # run_generation TEMPLATE_OWNER TEMPLATE_REPO
    TEMPLATE_OWNER=$1 TEMPLATE_REPO=$2
    TEMPLATE_SLUG="${TEMPLATE_OWNER}/${TEMPLATE_REPO}"
    OWNER=example-owner REPO=mint-check
    # shellcheck disable=SC1090
    . "$rules"
    local f out
    for f in "${gate[@]}"; do
        out="$work/${f//\//_}"
        cp "$repo/$f" "$out"
        sed -i -E "$SELF_NAME_SED" "$out"
        sed -i -E "$SELF_OWNER_SED" "$out"
        if cmp -s "$repo/$f" "$out"; then
            ok "$f unchanged by the self-name and self-owner rules (template $TEMPLATE_SLUG)"
        else
            bad "$f was rewritten by the mint rules (template $TEMPLATE_SLUG): $(diff "$repo/$f" "$out" | head -4 | tr '\n' ' ')"
        fi
    done
}

tr_owner=$(sed -n -E 's/^OWNER[[:space:]]*:=[[:space:]]*"([^"]+)".*/\1/p' "$repo/Justfile" | head -1)
tr_repo=$(sed -n -E 's/^REPO[[:space:]]*:=[[:space:]]*"([^"]+)".*/\1/p' "$repo/Justfile" | head -1)
if [ -n "$tr_owner" ] && [ -n "$tr_repo" ]; then :; else { echo "FAIL: cannot read OWNER/REPO from the Justfile" >&2; exit 1; }; fi
run_generation "$tr_owner" "$tr_repo"
run_generation metadatastician lintel

# 2. No gate file names the template at all.
for f in "${gate[@]}"; do
    if grep -qF -e "$tr_repo" "$repo/$f"; then
        bad "$f names the template '$tr_repo'; a gate file must name no repository (write <owner>/<repo>)"
    else
        ok "$f names no repository"
    fi
done

# 3. No workflow file is rewritten when the template itself is minted. First
# generation only, so only in the template tree: a minted repo's own workflows
# may name it (its crates, its scripts), and minting from it is done by hand.
if bash "$repo/scripts/is-template-tree.sh" "$repo"; then
    gate=()
    while IFS= read -r f; do gate+=("$f"); done < <(cd "$repo" && git ls-files --cached --others --exclude-standard .github/workflows)
    [ "${#gate[@]}" -ge 20 ] || { echo "FAIL: found only ${#gate[@]} workflow file(s)" >&2; exit 1; }
    run_generation "$tr_owner" "$tr_repo"
else
    echo "  SKIP  part 3, every workflow file mint-neutral (not the template tree; is-template-tree.sh says no)"
fi

# Negative control: the pre-fix comment WAS rewritten by these rules.
TEMPLATE_OWNER=$tr_owner TEMPLATE_REPO=$tr_repo TEMPLATE_SLUG="${tr_owner}/${tr_repo}" OWNER=example-owner REPO=mint-check
# shellcheck disable=SC1090
. "$rules"
old="# ${tr_owner}/${tr_repo}.json at the pin below), matched by workflow"
got=$(printf '%s\n' "$old" | sed -E "$SELF_NAME_SED")
if [ "$got" != "$old" ]; then
    ok "control: the rules rewrite the pre-fix comment"
else
    bad "control: the rules no longer rewrite a template-named comment; this test is vacuous"
fi
old="        if: github.repository == '${tr_owner}/${tr_repo}'"
if [ "$(printf '%s\n' "$old" | sed -E "$SELF_NAME_SED")" != "$old" ]; then
    ok "control: the rules rewrite a guard that names the template"
else
    bad "control: the rules no longer rewrite a template-named guard; part 3 is vacuous"
fi

[ "$fail" -eq 0 ] && { echo "gate_files_mint_neutral_test: all controls hold"; exit 0; }
echo "gate_files_mint_neutral_test: failed" >&2; exit 1
