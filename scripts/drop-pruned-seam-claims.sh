#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# drop-pruned-seam-claims.sh [ROOT] — remove, from a tree whose mint pruned the ABI/FFI
# seam (src/interface/), the template text that claims or names that seam.
#
# Why. The spine ships prose that says "this repository has a typed ABI/FFI seam" (the
# README), tells agents where to put ABI code (.github/copilot-instructions.md, .clinerules),
# and names the seam's paths in comments. A mint whose archetype prunes the seam (docs,
# rust-cli, julia-library) removes the seam but, until this script, kept the prose: a false
# claim about the repository, in the files readers and agents read first. (Owner ruling
# 2026-12-07: fix it for every archetype; the only change to an archetype's output is the
# removal of these claims.)
#
# It is data, not heuristics: SITES below lists each place by the exact lines that bound it.
# Fail-closed in both directions. A site that does not match exactly the expected number of
# times, or whose file is missing, STOPS the run with the site named (a stale entry means the
# template text moved and this list was not updated; tests/workflows/drop_pruned_seam_claims_test.sh
# runs it on the template tree so that is found before a mint finds it). Nothing is written
# unless every site matched.
#
# Machinery that tests for the seam (scripts/validate-template.sh, check-proofs.sh, the
# build/just recipes, the capability gates) is NOT touched: it is code that is correct in both
# states, not a claim. Other documents that describe the seam at length (docs/developer/,
# docs/onboarding/, docs/practice/, ...) are not yet handled here; see the PR description.
#
# Site format, one per line, fields separated by TAB:
#   FILE  MODE  COUNT  START_ERE  END_ERE  REPLACEMENT
#   MODE del   delete the lines START..END (inclusive)
#        delb  as del, and the blank line that follows, if any
#        rep   replace the lines START..END with REPLACEMENT (\n separates lines)
#   COUNT how many times START must match in FILE (every occurrence is handled)
#
# Usage: drop-pruned-seam-claims.sh [ROOT]      (default .)
# Exit:  0 done | 1 a site is stale (nothing written) | 2 usage
set -euo pipefail

root="${1:-.}"
[ -d "$root" ] || { echo "usage: drop-pruned-seam-claims.sh [ROOT]" >&2; exit 2; }
cd "$root"

T=$'\t'
sites=(
    "README.adoc${T}rep${T}1${T}^metadata, an AI-agent gatekeeper protocol, a formally-typed ABI/FFI seam\$${T}^\\(Idris2 \\+ Zig\\), container and reproducible-build scaffolding, and governance\$${T}metadata, an AI-agent gatekeeper protocol, container and reproducible-build scaffolding, and governance"
    "README.adoc${T}del${T}1${T}^\\* \\*Typed ABI/FFI seam\\*${T}with generated C headers\\.\$${T}"
    ".github/pull_request_template.md${T}del${T}1${T}^- \\[ \\] ABI/FFI changes validated${T}^- \\[ \\] ABI/FFI changes validated${T}"
    ".github/copilot-instructions.md${T}delb${T}1${T}^## ABI/FFI\$${T}^- Generated C headers in${T}"
    ".clinerules${T}delb${T}1${T}^# ABI/FFI \\(only if this repo has a src/interface/ seam${T}^# Headers: src/interface/generated/\\.\$${T}"
    ".github/workflows/e2e.yml.template${T}del${T}2${T}^      - 'src/interface/ffi/\\*\\*'\$${T}^      - 'src/interface/ffi/\\*\\*'\$${T}"
    "verification/proofs/idris2/MANIFEST${T}del${T}1${T}^# The repository's own ABI seam \\(src/interface/Abi/\\)${T}^# inherits these entries; restate the obligations in PROOF-STATUS\\.adoc\\.\$${T}"
    "docs/status/PROOF-NEEDS.adoc${T}rep${T}1${T}^TEMPLATE — these rows describe the example files the template ships under\$${T}^\`src/interface/\` and \`verification/proofs/\`\\. They are \\*not\\* obligations of a\$${T}TEMPLATE — these rows describe the example files the template ships under\\n\`verification/proofs/\`. They are *not* obligations of a"
)
for jf in Justfile .machine_readable/contractiles/Justfile; do
    sites+=(
        "${jf}${T}rep${T}1${T}^# Build the project with every detected language's toolchain \\(here: pack/idris2 for\$${T}^# the ABI, then \`zig build\` in src/interface/ffi\\)\\. Replace the delegation with a\$${T}# Build the project with every detected language's toolchain. Replace the delegation with a"
        "${jf}${T}rep${T}1${T}^# Run every detected language's tests: \`zig build test\` covers src/interface/ffi\$${T}^# fails here loudly instead of reporting a pass over nothing\\.\$${T}# Run every detected language's tests."
        "${jf}${T}rep${T}1${T}^# Run linter \\(\`zig fmt --check\` on src/interface/ffi; like \`test\`, it parses the\$${T}^# FFI sources only after \`just repo-init\` has filled the template tokens\\)\$${T}# Run every detected language's linter."
    )
done

# apply FILE MODE COUNT START END REPL — print the rewritten FILE on stdout; exit 3 when the
# START pattern does not match COUNT times, or an END pattern is not found after a START.
apply() {
    awk -v mode="$2" -v want="$3" -v s="$4" -v e="$5" -v repl="$6" '
        BEGIN { gsub(/\\n/, "\n", repl) }
        skip_blank { skip_blank = 0; if ($0 == "") next }
        inside { if ($0 ~ e) { inside = 0; if (mode == "delb") skip_blank = 1 }; next }
        $0 ~ s {
            n++
            if (mode == "rep") print repl
            if ($0 ~ e && s == e) { if (mode == "delb") skip_blank = 1; next }
            if ($0 ~ e && mode != "rep") { if (mode == "delb") skip_blank = 1; next }
            inside = 1; next
        }
        { print }
        END { if (inside || n != want) exit 3 }
    ' "$1"
}

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
i=0
for site in "${sites[@]}"; do
    IFS=$'\t' read -r f mode count start end repl <<<"$site"
    i=$((i + 1))
    if [ ! -f "$f" ]; then echo "drop-pruned-seam-claims: site $i: $f is missing (stale entry)" >&2; exit 1; fi
    # Later sites in one file read the earlier rewrites.
    src="$f"; [ ! -f "$work/$f" ] || src="$work/$f"
    mkdir -p "$work/$(dirname "$f")"
    if ! apply "$src" "$mode" "$count" "$start" "$end" "$repl" > "$work/$f.new"; then
        echo "drop-pruned-seam-claims: site $i in $f no longer matches $count time(s) (stale entry): $start" >&2
        exit 1
    fi
    mv "$work/$f.new" "$work/$f"
done

# Every site matched: write them.
( cd "$work" && find . -type f -print0 ) | while IFS= read -r -d '' rel; do
    rel="${rel#./}"
    cat "$work/$rel" > "$rel"
done
echo "drop-pruned-seam-claims: ${i} site(s) rewritten"
