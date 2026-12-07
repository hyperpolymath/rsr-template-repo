#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# drop_pruned_seam_claims_test.sh — scripts/drop-pruned-seam-claims.sh on the template tree:
# every listed site matches (a stale entry is found here, not by a mint), the only changes are
# the removal of the seam claims (nothing else moves), and it fails closed, writing nothing,
# when a site no longer matches.
set -uo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# The sites name template text; a minted repo no longer has it.
if ! bash "$repo/scripts/is-template-tree.sh" "$repo"; then
    echo "SKIP: not the template tree (is-template-tree.sh says no)"; exit 0
fi
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
fails=0
ok()  { echo "  PASS: $*"; }
bad() { echo "  FAIL: $*" >&2; fails=$((fails + 1)); }
yes() { local d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
no()  { local d="$1"; shift; if "$@"; then bad "$d"; else ok "$d"; fi; }


fresh() { rm -rf "${work:?}/$1"; mkdir -p "$work/$1"; (cd "$repo" && git ls-files -z | tar --null -T - -cf -) | tar -xf - -C "$work/$1"; }
files=(README.adoc .github/pull_request_template.md .github/copilot-instructions.md .clinerules
       .github/workflows/e2e.yml.template verification/proofs/idris2/MANIFEST docs/status/PROOF-NEEDS.adoc
       Justfile .machine_readable/contractiles/Justfile
       docs/onboarding/llm-warmup-user.adoc docs/onboarding/llm-warmup-dev.adoc docs/onboarding/QUICKSTART-DEV.adoc
       docs/practice/AI-CONVENTIONS.adoc docs/RSR_OUTLINE.adoc docs/status/READINESS.adoc .gitignore
       www/.well-known/humans.txt build/guix.scm docs/README.adoc docs/AFFIRMATION.adoc)

fresh t
bash "$repo/scripts/drop-pruned-seam-claims.sh" "$work/t" > "$work/t.out" 2> "$work/t.err"
yes "every site matches on the template tree" test "$?" -eq 0
yes "it prints the seam-only page it removed, one path per line, on stdout" test "$(cat "$work/t.out")" = "docs/developer/ABI-FFI-README.adoc"
no "the seam-only page is gone" test -e "$work/t/docs/developer/ABI-FFI-README.adoc"
yes "control: the other developer pages stay" test -f "$work/t/docs/developer/README.adoc" -a -f "$work/t/docs/developer/invariant-path.adoc"

# No claim or path is left. Not counted: MANIFEST rows `src/interface|` (rows, removed by the prune step) and the one
# historical sentence in RSR_OUTLINE.adoc that records a past rename (a record of what was, left as written).
leaks=""
for f in "${files[@]}"; do
    if grep -v '^src/interface|' "$work/t/$f" | grep -v 'which was renamed to lowercase' | grep -q 'src/interface\|Typed ABI/FFI seam\|formally-typed ABI/FFI\|Idris2 ABI, Zig FFI\|ABI seam typechecks'; then leaks="$leaks $f"; fi
done
if [ -z "$leaks" ]; then ok "no seam claim or path is left in the ${#files[@]} listed files"; else bad "claims left in:$leaks"; fi

# Nothing else moves: every added line is one of the reworded ones.
unexpected=""
for f in "${files[@]}"; do
    while IFS= read -r l; do
        # shellcheck disable=SC2016  # the backticks are literal AsciiDoc, not command substitution
        case "$l" in
            '') ;;
            '> metadata, an AI-agent gatekeeper protocol, container and reproducible-build scaffolding, and governance') ;;
            "> \`verification/proofs/\`. They are *not* obligations of a") ;;
            "> # Build the project with every detected language's toolchain. Replace the delegation with a") ;;
            "> # Run every detected language's tests.") ;;
            "> # Run every detected language's linter.") ;;
            '> (`rsr-template-repo_chora.deed`), Guix and') ;;
            '> The scaffolding is `.machine_readable/` (descriptiles, contractiles,') ;;
            '> The golden path is `just test && just quality`.') ;;
            '>   *paths* (e.g. `src/Module.idr`), never vague claims.') ;;
            '> # ...but never track Idris2 typecheck output. `idris2 --typecheck` writes compiled') ;;
            '> # .ttc/.ttm under build/ttc/; these are generated artifacts.') ;;
            '>   (description "The estate'"'"'s repository template: the RSR layout, CI gates, and the provisioning set (launcher, Justfile,') ;;
            '> | `developer/`     | Developer-facing deep dives (tooling integrations).') ;;
            *) unexpected="$unexpected [$f: $l]" ;;
        esac
    done < <(diff "$repo/$f" "$work/t/$f" | grep '^>' || true)
done
if [ -z "$unexpected" ]; then ok "the only added lines are the fourteen reworded ones"; else bad "unexpected added lines:$unexpected"; fi
moved=""
for f in LICENSE CHANGELOG.adoc scripts/check-proofs.sh build/just/validate.just docs/governance/CRG-AUDIT-TEMPLATE.adoc docs/governance/MAINTENANCE-CHECKLIST.adoc docs/governance/TEMPLATE-STANDARDS-AUDIT.adoc docs/status/TEST-NEEDS.adoc; do cmp -s "$repo/$f" "$work/t/$f" || moved="$moved $f"; done
if [ -z "$moved" ]; then ok "control: files outside the sites, the governance audits included, are byte-identical"; else bad "files outside the sites changed:$moved"; fi

# Fail closed: a stale site stops the run and nothing is written.
fresh s
sed -i 's|^\* \*Typed ABI/FFI seam\*|* *Typed seam*|' "$work/s/README.adoc"
cp "$work/s/.clinerules" "$work/clinerules.before"
if bash "$repo/scripts/drop-pruned-seam-claims.sh" "$work/s" 2>"$work/err"; then bad "control: a stale site was accepted"
elif grep -q 'stale entry' "$work/err"; then ok "control: a stale site stops the run, naming it"
else bad "control: stale run failed without naming the site"; fi
yes "control: nothing was written when a site was stale" cmp -s "$work/s/.clinerules" "$work/clinerules.before"
yes "control: the seam-only page is still there when a site was stale" test -f "$work/s/docs/developer/ABI-FFI-README.adoc"
fresh m
rm "$work/m/.clinerules"
no "control: a missing file stops the run" bash "$repo/scripts/drop-pruned-seam-claims.sh" "$work/m"
fresh p
rm "$work/p/docs/developer/ABI-FFI-README.adoc"
no "control: a missing seam-only page stops the run" bash "$repo/scripts/drop-pruned-seam-claims.sh" "$work/p"
# A second run on an already-cleaned tree is stale by design (the mint runs it once).
no "control: a second run is refused (claims already gone)" bash "$repo/scripts/drop-pruned-seam-claims.sh" "$work/t"

if [ "$fails" -eq 0 ]; then echo "drop_pruned_seam_claims_test: all checks passed"; exit 0; fi
echo "drop_pruned_seam_claims_test: $fails check(s) FAILED" >&2; exit 1
