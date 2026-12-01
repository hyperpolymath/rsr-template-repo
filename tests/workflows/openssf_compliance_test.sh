#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Controls for scripts/check-openssf-compliance.sh. A PASS proves nothing
# without planted failures, so: a valid deed tree passes; a tree with only
# retired .a2ml files fails; a deed lacking (status) or (identity) fails;
# CHANGELOG.adoc is accepted and a missing CHANGELOG fails; an unfilled
# brace token in the deed, in docs, or in a legacy .a2ml fails.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHECKER="$ROOT/scripts/check-openssf-compliance.sh"
F=$(mktemp -d); trap 'rm -rf "$F"' EXIT
# The checker must not see the CI job's own repo name (template exemption).
export GITHUB_REPOSITORY="hyperpolymath/rsr-template-repo"

# Tokens are assembled at run time so this file itself carries no literal
# brace token for check-mint-tokens.sh to flag.
TOK="{""{"
DEED_OK='(repo-deed
  :repo-uuid #uuid"8e515699-3fb9-8785-8883-ef2a100c2e02"
  (identity (name "x"))
  (status (phase active)))'

# mk DIR — a fixture repo that satisfies every file check. Its checker scripts
# are the real ones (found via the checker's own directory), not copies.
mk() {
  local d="$1"; rm -rf "$d"; mkdir -p "$d/.machine_readable" "$d/docs"
  git -C "$d" init -q
  printf 'x\n' > "$d/LICENSE"; printf 'x\n' > "$d/CONTRIBUTING.adoc"
  printf '= x\n' > "$d/README.adoc"; printf '= Changelog\n' > "$d/CHANGELOG.adoc"
  for i in $(seq 12); do printf 'security policy line %s\n' "$i"; done > "$d/SECURITY.adoc"
  printf '%s\n' "$DEED_OK" > "$d/x_chora.deed"
}
pass() { bash "$CHECKER" "$1" >"$F/out" 2>&1 || { echo "FAIL: rejected $2" >&2; cat "$F/out" >&2; exit 1; }; }
fail() { # DIR WHAT NEEDLE
  if bash "$CHECKER" "$1" >"$F/out" 2>&1; then echo "FAIL: accepted $2" >&2; exit 1; fi
  grep -qF "$3" "$F/out" || { echo "FAIL: $2 failed but did not report '$3'" >&2; cat "$F/out" >&2; exit 1; }
}

R="$F/r"
mk "$R"; pass "$R" "valid tree with CHANGELOG.adoc and a chora deed"

# Only .a2ml, no deed (the llm-grace shape): must fail, and must say why.
mk "$R"; rm "$R/x_chora.deed"
printf '[x]\n' > "$R/.machine_readable/STATE.a2ml"
printf '[x]\n' > "$R/.machine_readable/ECOSYSTEM.a2ml"
fail "$R" ".a2ml-only tree" "_chora.deed is required"

# .a2ml files do not stand in for a deed that lacks the clauses.
mk "$R"; printf '(repo-deed :repo-uuid #uuid"8e515699-3fb9-8785-8883-ef2a100c2e02" (identity (name "x")))\n' > "$R/x_chora.deed"
printf '[x]\n' > "$R/.machine_readable/STATE.a2ml"
fail "$R" "deed without (status)" "no (status"
mk "$R"; printf '(repo-deed :repo-uuid #uuid"8e515699-3fb9-8785-8883-ef2a100c2e02" (status (phase active)))\n' > "$R/x_chora.deed"
fail "$R" "deed without (identity)" "no (identity"

# Other OpenSSF files still enforced.
mk "$R"; rm "$R/CHANGELOG.adoc"; fail "$R" "missing CHANGELOG" "CHANGELOG"
mk "$R"; printf '# c\n' > "$R/CHANGELOG.md"; rm "$R/CHANGELOG.adoc"; pass "$R" "CHANGELOG.md"
mk "$R"; rm "$R/SECURITY.adoc"; fail "$R" "missing SECURITY" "SECURITY"
mk "$R"; rm "$R/LICENSE"; fail "$R" "missing LICENSE" "LICENSE"
mk "$R"; rm "$R/CONTRIBUTING.adoc"; fail "$R" "missing CONTRIBUTING" "CONTRIBUTING"
mk "$R"; rm "$R/README.adoc"; fail "$R" "missing README" "README"

# Placeholders: the deed, docs, and a stray legacy file are all covered.
mk "$R"; printf '(repo-deed (identity (name "%sREPO_NAME}}")) (status (phase active)) :repo-uuid #uuid"8e515699-3fb9-8785-8883-ef2a100c2e02")\n' "$TOK" > "$R/x_chora.deed"
fail "$R" "token in the deed" "x_chora.deed"
mk "$R"; printf '= d\n%sPROJECT_OWNER}}\n' "$TOK" > "$R/docs/guide.adoc"
fail "$R" "token in docs" "docs/guide.adoc"
mk "$R"; printf '[x]\nrepo = "%sREPO}}"\n' "$TOK" > "$R/.machine_readable/ECOSYSTEM.a2ml"
fail "$R" "token in a legacy .a2ml" "ECOSYSTEM.a2ml"
mk "$R"; printf '= d\nReplace every {{PLACEHOLDER}} value.\n' > "$R/docs/guide.adoc"
pass "$R" "metasyntactic {{PLACEHOLDER}} prose"

echo "PASS: openssf_compliance_test"
