#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# test_needs_stub_test.sh — a mint replaces docs/status/TEST-NEEDS.adoc with an empty, child-owned
# stub that claims nothing (owner ruling 2026-12-08), the way it replaces ROADMAP.adoc. The template
# keeps its own inventory.
#
# This is the static half (no mint needed, runs anywhere): the stub itself, and that the recipe and
# chain-mint treat TEST-NEEDS exactly as they treat ROADMAP. The live half (a real plain, docs, rust-cli
# and julia-library mint: the stub is what lands, it is declared, drift and validate pass) is section 8
# of tests/e2e/docs_mint_test.sh.
#
# Usage: bash tests/workflows/test_needs_stub_test.sh        Exit: 0 all hold | 1 a check failed
set -uo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TN_IN="$ROOT/build/templates/TEST-NEEDS.adoc.in"
RECIPE="$ROOT/build/just/repo-init.just"
CHAIN="$ROOT/scripts/chain-mint.sh"
TEMPLATE_DOC="$ROOT/docs/status/TEST-NEEDS.adoc"
if [ ! -f "$TN_IN" ]; then echo "Self-skipping: $TN_IN not found (repo is already instantiated)."; exit 0; fi

FAILS=0; CASES=0
ok()  { CASES=$((CASES+1)); echo "  PASS  $1"; }
bad() { CASES=$((CASES+1)); FAILS=$((FAILS+1)); echo "  FAIL  $1" >&2; }
# claims: a CRG grade, a completed item, a status mark, a table row, a module list, the template's name
CLAIM_RE='CRG|ACHIEVED|\[x\]|✅|PASSING|^\|[^=]|Source modules|rsr-template-repo'
WORK="$(mktemp -d)"; trap 'rm -rf -- "$WORK"' EXIT

# 1. the detector is not vacuous: it fires on the template's own inventory
if grep -Eq "$CLAIM_RE" "$TEMPLATE_DOC"; then ok "control: the claim detector fires on the template's own TEST-NEEDS"
else bad "control: the claim detector finds nothing in the template's TEST-NEEDS (it would prove nothing)"; fi
# 2. the stub claims nothing
if ! grep -Eq "$CLAIM_RE" "$TN_IN"; then ok "the stub holds no claim line"; else bad "the stub holds a claim line"; grep -En "$CLAIM_RE" "$TN_IN" >&2; fi
# 3. a stub with a claim added is refused by the same detector
{ cat "$TN_IN"; echo "== CRG Grade: C — ACHIEVED"; } > "$WORK/claiming.adoc"
if grep -Eq "$CLAIM_RE" "$WORK/claiming.adoc"; then ok "control: a stub that claims a CRG grade is caught"; else bad "control: a claiming stub was not caught"; fi
# 4. it renders: the only brace token is the project name, and it becomes the child's title
tokens="$(grep -o '{{[A-Za-z_]*}}' "$TN_IN" | sort -u | tr '\n' ' ')"
if [ "$tokens" = '{{PROJECT_NAME}} ' ]; then ok "the stub uses only {{PROJECT_NAME}}"; else bad "unexpected brace tokens in the stub: $tokens"; fi
sed 's/{{PROJECT_NAME}}/MintCheck/g' "$TN_IN" > "$WORK/rendered.adoc"
if grep -qxF '= MintCheck TEST-NEEDS' "$WORK/rendered.adoc" && ! grep -q '{{' "$WORK/rendered.adoc"; then ok "rendered, the title is the child's name and no token is left"
else bad "the rendered stub is wrong"; fi
if sed -n 1p "$TN_IN" | grep -q '^// SPDX-License-Identifier: ' && sed -n 1p "$TN_IN" | cmp -s - <(sed -n 1p "$TEMPLATE_DOC"); then ok "the stub carries the same SPDX header line as the document it replaces (no licence is changed)"
else bad "the stub's SPDX header differs from the template document's"; fi
# 5. the recipe installs it where it installs ROADMAP, and declares it as the child's own
if grep -Fq 'cp build/templates/TEST-NEEDS.adoc.in docs/status/TEST-NEEDS.adoc' "$RECIPE" \
   && [ "$(grep -n 'cp build/templates/ROADMAP.adoc.in' "$RECIPE" | cut -d: -f1)" -lt "$(grep -n 'cp build/templates/TEST-NEEDS.adoc.in' "$RECIPE" | cut -d: -f1)" ] \
   && [ "$(grep -n 'cp build/templates/TEST-NEEDS.adoc.in' "$RECIPE" | cut -d: -f1)" -lt "$(grep -n 'rm -rf build/templates' "$RECIPE" | head -1 | cut -d: -f1)" ]; then
    ok "repo-init installs the stub next to ROADMAP, before build/templates is removed"
else bad "repo-init does not install the stub the way it installs ROADMAP"; fi
if grep -F '_list diverged' "$RECIPE" | grep -Fq 'docs/status/ROADMAP.adoc docs/status/TEST-NEEDS.adoc' \
   && grep -F '_owned=(' "$RECIPE" | grep -Fq 'docs/status/ROADMAP.adoc docs/status/TEST-NEEDS.adoc'; then
    ok "TEST-NEEDS is declared (variant (paths :diverged)) and owned, wherever ROADMAP is"
else bad "TEST-NEEDS is not declared wherever ROADMAP is"; fi
# 6. every place that names ROADMAP as a file the new mint owns names TEST-NEEDS too
for what in 'IDENTITY=(' 'OWNED=('; do
    if grep -F "$what" "$CHAIN" | grep -Fq 'docs/status/ROADMAP.adoc docs/status/TEST-NEEDS.adoc'; then ok "chain-mint $what lists TEST-NEEDS with ROADMAP"
    else bad "chain-mint $what does not list TEST-NEEDS with ROADMAP"; fi
done
# 7. control: the wiring checks catch the omission
sed 's# docs/status/TEST-NEEDS.adoc##g' "$RECIPE" > "$WORK/recipe-without.just"
if grep -F '_list diverged' "$WORK/recipe-without.just" | grep -Fq 'docs/status/TEST-NEEDS.adoc'; then bad "control: the omission was not seen"; else ok "control: a recipe without the declaration is seen as missing it"; fi

echo ""
if [ "$FAILS" -ne 0 ]; then echo "test_needs_stub_test: ${FAILS} of ${CASES} checks FAILED" >&2; exit 1; fi
echo "test_needs_stub_test: ${CASES} checks passed"
