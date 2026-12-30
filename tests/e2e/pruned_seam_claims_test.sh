#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# pruned_seam_claims_test.sh — e2e, per archetype: a mint that prunes the ABI/FFI seam no longer
# says it has one. docs, rust-cli and julia-library are each minted for real and must carry no
# "Typed ABI/FFI seam" claim and no seam path in the files scripts/drop-pruned-seam-claims.sh
# cleans; a plain mint (which keeps the seam) is the control and keeps every one of those lines.
# A mint from a template whose cleanup site is stale must STOP, naming the site (fail closed).
# Needs just, rustc, nickel, yq, uuidgen, bun and git; a missing one is a FAIL, never a skip.
# Usage: bash tests/e2e/pruned_seam_claims_test.sh
set -uo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
if [ ! -d "$repo/archetypes/docs" ]; then echo "Self-skipping: archetypes/docs not found (repo is already instantiated)."; exit 0; fi
work="$(mktemp -d)"; trap 'rm -rf -- "$work"' EXIT
pass=0; failed=0
ok()  { pass=$((pass + 1)); echo "  PASS: $*"; }
bad() { failed=$((failed + 1)); echo "  FAIL: $*" >&2; }
g() { git -c user.name=fixture -c user.email=fixture@example.org -c commit.gpgsign=false "$@"; }
for tool in just rustc nickel yq uuidgen bun git; do
    command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: $tool is required to run a real mint (not skipping)" >&2; exit 1; }
done

T="$work/template"; mkdir -p "$T"
(cd "$repo" && git ls-files -z --cached --others --exclude-standard \
    | while IFS= read -r -d '' p; do if [ -e "$p" ] || [ -L "$p" ]; then printf '%s\0' "$p"; fi; done \
    | tar --null -T - -cf -) | tar -xf - -C "$T" || { echo "FAIL: cannot snapshot the template" >&2; exit 1; }
if ! { g -C "$T" init -qb main && g -C "$T" add -A && g -C "$T" commit -qm "template under test"; }; then echo "FAIL: cannot commit the snapshot" >&2; exit 1; fi

mint() { # NAME [ARCHETYPE]   (TPL=DIR mints from another template snapshot; default $T)
    local name="$1" arch="${2:-}" dir="$work/$1" tpl="${TPL:-$T}"
    mkdir -p "$dir"
    g -C "$tpl" checkout-index -a --prefix="$dir/" || return 1
    g -C "$dir" init -qb main && g -C "$dir" add -A && g -C "$dir" commit -qm "Initial commit" || return 1
    g -C "$dir" remote add origin https://github.com/hyperpolymath/mintcheck.git
    (cd "$dir" && OWNER=hyperpolymath REPO=mintcheck PROJECT_NAME=MintCheck RSR_TEMPLATE_URL="$tpl" RSR_NON_INTERACTIVE=1 \
        RSR_MINT_TOOL_CACHE="$work/tools" AUTHOR="Fixture Author" AUTHOR_EMAIL=fixture@example.org \
        PROJECT_DESCRIPTION="seam claims control" just repo-init ${arch:+"$arch"} </dev/null) > "$work/$name.log" 2>&1
}
files=(README.adoc .github/pull_request_template.md .github/copilot-instructions.md .clinerules
       .github/workflows/e2e.yml.template verification/proofs/idris2/MANIFEST docs/status/PROOF-NEEDS.adoc
       Justfile .machine_readable/contractiles/Justfile
       docs/onboarding/llm-warmup-user.adoc docs/onboarding/llm-warmup-dev.adoc docs/onboarding/QUICKSTART-DEV.adoc
       docs/practice/AI-CONVENTIONS.adoc docs/status/READINESS.adoc .gitignore www/.well-known/humans.txt build/guix.scm
       docs/README.adoc docs/AFFIRMATION.adoc)
# claims_in DIR — print the files that still name the seam (MANIFEST rows `src/interface|` are rows, not claims).
claims_in() {
    local f
    for f in "${files[@]}"; do
        if [ -f "$1/$f" ] && grep -v '^src/interface|' "$1/$f" | grep -qi 'src/interface\|ABI/FFI seam\|Idris2 ABI\|ABI seam\|(ABI/FFI, tooling'; then echo "$f"; fi
    done
}

for arch in docs rust-cli julia-library; do
    echo "── $arch ──"
    if ! mint "$arch" "$arch"; then bad "$arch mint failed (see $work/$arch.log)"; tail -10 "$work/$arch.log" >&2; continue; fi
    if [ -e "$work/$arch/src/interface" ]; then bad "$arch: the seam was not pruned (the test assumes it is)"; continue; fi
    left="$(claims_in "$work/$arch" | tr '\n' ' ')"
    if [ -z "$left" ]; then ok "$arch: no seam claim or path is left in the cleaned files"; else bad "$arch: still names the seam in: $left"; fi
    if grep -q 'Typed ABI/FFI seam' "$work/$arch/README.adoc"; then bad "$arch: README still claims a typed ABI/FFI seam"; else ok "$arch: README makes no ABI/FFI seam claim"; fi
    # The page that exists only to document the seam, and the manifest that budgets seam sources,
    # are removed with it and declared removed, as the seam itself is.
    removed_list="$(cd "$work/$arch" && bash scripts/deed-field.sh --list "$work/$arch/mintcheck_chora.deed" variant/paths removed 2>/dev/null)"
    for gone in docs/developer/ABI-FFI-README.adoc .machine_readable/configs/eclexiaiser.toml; do
        if [ -e "$work/$arch/$gone" ]; then bad "$arch: $gone survived the prune"; else ok "$arch: $gone is removed"; fi
        if grep -Fxq "$gone" <<<"$removed_list"; then ok "$arch: $gone is declared in (variant (paths :removed))"; else bad "$arch: $gone is removed but not declared"; fi
    done
    if [ -f "$work/$arch/docs/developer/README.adoc" ]; then ok "$arch: control: the other developer pages stay"; else bad "$arch: docs/developer/README.adoc was lost"; fi
done

echo "── plain (control: keeps the seam, keeps the claims) ──"
if mint plain; then
    if [ -d "$work/plain/src/interface" ]; then ok "control: plain mint keeps src/interface"; else bad "control: plain mint lost src/interface"; fi
    n=0; for f in "${files[@]}"; do if grep -qi 'src/interface\|ABI/FFI seam\|Idris2 ABI\|ABI seam\|(ABI/FFI, tooling' "$work/plain/$f"; then n=$((n + 1)); fi; done
    if [ "$n" -eq "${#files[@]}" ]; then ok "control: plain mint keeps the seam text in all ${#files[@]} files"; else bad "control: plain mint lost seam text ($n of ${#files[@]} files still carry it)"; fi
    for kept in docs/developer/ABI-FFI-README.adoc .machine_readable/configs/eclexiaiser.toml; do
        if [ -f "$work/plain/$kept" ]; then ok "control: plain mint keeps $kept"; else bad "control: plain mint lost $kept"; fi
    done
    if (cd "$work/plain" && bash scripts/deed-field.sh --list "$work/plain/mintcheck_chora.deed" variant/paths removed 2>/dev/null) | grep -q 'ABI-FFI-README\|eclexiaiser'; then bad "control: plain mint declares them removed"; else ok "control: plain mint does not declare them removed"; fi
else bad "plain mint failed"; tail -10 "$work/plain.log" >&2; fi

echo "── stale site (fail closed: the MINT stops, not only the helper) ──"
# A cleanup site that no longer matches makes the helper exit 1 without writing. The recipe once read
# it through < <(…), which loses that status, so the mint went on with every claim in place (Codex
# review of catachresis-colloquium/Cytoville#44). Here a real docs mint meets a real stale site.
T2="$work/template-stale"; mkdir -p "$T2"
g -C "$T" archive HEAD | tar -xf - -C "$T2"
sed -i 's|^\* \*Typed ABI/FFI seam\*|* *Typed seam*|' "$T2/README.adoc"
if grep -q '^\* \*Typed seam\*' "$T2/README.adoc" && { g -C "$T2" init -qb main && g -C "$T2" add -A && g -C "$T2" commit -qm "template with a stale seam site"; }; then
    if TPL="$T2" mint stale docs; then bad "a mint with a stale seam-cleanup site succeeded (the failure was swallowed)"
    elif grep -q 'stale entry' "$work/stale.log" && grep -q 'drop-pruned-seam-claims.sh failed' "$work/stale.log"; then ok "a stale seam-cleanup site stops the mint, naming the site"
    else bad "the stale mint failed, but not at the seam cleanup (see $work/stale.log)"; tail -10 "$work/stale.log" >&2; fi
else bad "could not make the README site stale (the fixture proves nothing)"; fi

echo; echo "pruned_seam_claims_test: $pass checks passed, $failed failed"
[ "$failed" -eq 0 ]
