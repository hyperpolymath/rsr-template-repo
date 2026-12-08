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
# states, not a claim. Deliberately untouched: the governance audits (historical records of the
# template as it was) and one historical sentence in docs/RSR_OUTLINE.adoc. docs/status/TEST-NEEDS.adoc
# (a test inventory of the template itself) is not trimmed here: the mint replaces it with an empty,
# child-owned stub (build/templates/TEST-NEEDS.adoc.in).
#
# Site format, one per line, fields separated by TAB:
#   FILE  MODE  COUNT  START_ERE  END_ERE  REPLACEMENT
#   MODE del   delete the lines START..END (inclusive)
#        delb  as del, and the blank line that follows, if any
#        rep   replace the lines START..END with REPLACEMENT (\n separates lines)
#   COUNT how many times START must match in FILE (every occurrence is handled)
#
# Output: the paths of the seam-only pages it removed, one per line, on stdout (repo-init declares them
#         in (variant (paths :removed))); a summary on stderr.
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

# Pages that only MENTION the seam in passing (reworded or trimmed at exact sites).
sites+=(
    "docs/onboarding/llm-warmup-user.adoc${T}rep${T}1${T}^\\(\`rsr-template-repo_chora\\.deed\`\\), a typed ABI/FFI seam \\(Idris2 over Zig\\), Guix and\$${T}^\\(\`rsr-template-repo_chora\\.deed\`\\), a typed ABI/FFI seam \\(Idris2 over Zig\\), Guix and\$${T}(\`rsr-template-repo_chora.deed\`), Guix and"
    "docs/onboarding/llm-warmup-dev.adoc${T}delb${T}1${T}^The template's own code is the ABI/FFI seam that every minted repo inherits:\$${T}^\\* \`src/interface/generated/\`: C headers generated from the ABI\\.\$${T}"
    "docs/onboarding/llm-warmup-dev.adoc${T}rep${T}1${T}^Everything else is scaffolding: \`\\.machine_readable/\` \\(descriptiles, contractiles,\$${T}^Everything else is scaffolding: \`\\.machine_readable/\` \\(descriptiles, contractiles,\$${T}The scaffolding is \`.machine_readable/\` (descriptiles, contractiles,"
    "docs/onboarding/llm-warmup-dev.adoc${T}rep${T}1${T}^The golden path is \`just test && just quality\`\\. In the template itself \`test\` and\$${T}^deliberate\\. Test a change to the FFI in a scratch copy after \`repo-init\`\\.\$${T}The golden path is \`just test && just quality\`."
    "docs/onboarding/QUICKSTART-DEV.adoc${T}del${T}1${T}^├── src/interface/Abi/ ${T}^├── ffi/zig/ ${T}"
    "docs/practice/AI-CONVENTIONS.adoc${T}delb${T}1${T}^=== ABI/FFI Standard\$${T}^- Generated C headers: \`src/interface/generated/\`\\.\$${T}"
    "docs/RSR_OUTLINE.adoc${T}del${T}1${T}^\\|\`src/interface/Abi/\`\$${T}^\\|Auto-generated C headers from Idris2 ABI\$${T}"
    "docs/status/READINESS.adoc${T}rep${T}1${T}^  \\*paths\\* \\(e\\.g\\. \`src/interface/Abi/Module\\.idr\`\\), never vague claims\\.\$${T}^  \\*paths\\* \\(e\\.g\\. \`src/interface/Abi/Module\\.idr\`\\), never vague claims\\.\$${T}  *paths* (e.g. \`src/Module.idr\`), never vague claims."
    ".gitignore${T}rep${T}1${T}^# \\.\\.\\.but never track Idris2 typecheck output\\. \`idris2 --typecheck src/interface/abi\\.ipkg\`\$${T}^# writes compiled \\.ttc/\\.ttm under build/ttc/; these are generated artifacts\\.\$${T}# ...but never track Idris2 typecheck output. \`idris2 --typecheck\` writes compiled\\n# .ttc/.ttm under build/ttc/; these are generated artifacts."
    "www/.well-known/humans.txt${T}del${T}1${T}^Components: Idris2 ABI, Zig FFI\$${T}^Components: Idris2 ABI, Zig FFI\$${T}"
    "build/guix.scm${T}rep${T}1${T}^  \\(description \"The estate's repository template: the RSR layout, an Idris2 ABI\$${T}^seam with a Zig FFI, CI gates, and the provisioning set \\(launcher, Justfile,\$${T}  (description \"The estate's repository template: the RSR layout, CI gates, and the provisioning set (launcher, Justfile,"
    "docs/README.adoc${T}rep${T}1${T}^\\| \`developer/\`     \\| Developer-facing deep dives \\(ABI/FFI, tooling integrations\\)\\.\$${T}^\\| \`developer/\`     \\| Developer-facing deep dives \\(ABI/FFI, tooling integrations\\)\\.\$${T}| \`developer/\`     | Developer-facing deep dives (tooling integrations)."
    "docs/AFFIRMATION.adoc${T}del${T}1${T}^\\| _e\\.g\\. The ABI seam typechecks_ ${T}^\\| _e\\.g\\. The ABI seam typechecks_ ${T}"
)
for jf in Justfile .machine_readable/contractiles/Justfile; do
    sites+=("${jf}${T}del${T}1${T}^    #   - Thread safety \\(mutex in FFI modules\\)\$${T}^    #   - ABI/FFI contract \\(declarations match exports\\)\$${T}")
done

# Pages that exist only to document the seam: removed. Their paths are printed, one per line,
# on stdout, so repo-init declares them in (variant (paths :removed)).
seam_only_pages=(docs/developer/ABI-FFI-README.adoc)

# apply FILE MODE COUNT START END REPL — print the rewritten FILE on stdout; exit 3 when the
# START pattern does not match COUNT times, or an END pattern is not found after a START.
apply() {
    # The patterns travel in the environment, not through `awk -v`: -v processes backslash escapes
    # (gawk turns \( into a bare paren), which silently changes the regex.
    SEAM_S="$4" SEAM_E="$5" SEAM_R="$6" awk -v mode="$2" -v want="$3" '
        BEGIN { s = ENVIRON["SEAM_S"]; e = ENVIRON["SEAM_E"]; repl = ENVIRON["SEAM_R"]; gsub(/\\n/, "\n", repl) }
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

for page in "${seam_only_pages[@]}"; do
    if [ ! -f "$page" ]; then echo "drop-pruned-seam-claims: seam-only page $page is missing (stale entry)" >&2; exit 1; fi
done

# Every site matched: write them.
( cd "$work" && find . -type f -print0 ) | while IFS= read -r -d '' rel; do
    rel="${rel#./}"
    cat "$work/$rel" > "$rel"
done
for page in "${seam_only_pages[@]}"; do
    # Listed pages only, each a regular file named in this script; never a variable that can be empty.
    rm -f -- "${page:?}"
    printf '%s\n' "$page"
done
echo "drop-pruned-seam-claims: ${i} site(s) rewritten, ${#seam_only_pages[@]} seam-only page(s) removed" >&2
