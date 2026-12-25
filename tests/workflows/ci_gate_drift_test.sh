#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# ci_gate_drift_test.sh — controls for scripts/ci-gate-drift.sh, the stage-1
# drift gate between the deed's (ci-gate …) clause and the suite profile
# (.github/workflows/README.adoc). Each refusal has a passing case beside it, so the gate
# cannot pass because it stopped looking.
#
#   pin       extracted from both jobs; both must name the same full 40-hex SHA
#   refusals  different pins, a tag, an abbreviated SHA, a missing gate-pr job,
#             no suite call at all, a commented-out call that must not count
#   drift     a local profile (CI_GATE_PROFILE_FILE): equal passes; a check only
#             in the deed, a check only in the profile, another repository,
#             invalid JSON, a missing file, and a deed with no clause all fail
#   fetch     a fake curl: a 404 and a deed_lint.js with the wrong sha256 are refused
#   emit      the profile derived from the deed is JCS, equal to the drift input,
#             and a deed with no clause is refused
#
# No network is used when a verified local deed_lint.js is found (CI_GATE_DEED_LINT,
# or a standards checkout at STANDARDS_DIR, default ../standards, whose file has
# the pinned sha256). Otherwise the pinned file is fetched once from
# raw.githubusercontent.com and checked against that sha256, by the script itself.
# bun and jq are required and their absence fails the test: it never skips.
#
# Usage: bash tests/workflows/ci_gate_drift_test.sh
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
script="$repo/scripts/ci-gate-drift.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fails=0
pass() { printf '  PASS  %s\n' "$1"; }
bad()  { printf '  FAIL  %s\n' "$1"; fails=$((fails + 1)); }

for tool in bun jq; do
  command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: $tool is required (not skipping: a skipped drift gate is no gate)" >&2; exit 1; }
done

# expect_rc LABEL WANT_RC OUTFILE CMD... — run, capture stdout+stderr in OUTFILE.
expect_rc() {
  local label="$1" want="$2" out="$3"; shift 3
  "$@" >"$out" 2>&1; local rc=$?
  if [ "$rc" -eq "$want" ]; then pass "$label (exit $rc)"; else bad "$label: wanted exit $want, got $rc: $(head -c 400 "$out")"; fi
}
has() { # has FILE TEXT LABEL
  if grep -qF -- "$2" "$1"; then pass "$3"; else bad "$3: '$2' not in: $(head -c 400 "$1")"; fi
}

SHA_A=1111111111111111111111111111111111111111
SHA_B=2222222222222222222222222222222222222222
SUITE=hyperpolymath/proven-cicd-and-workflows
caller() { # caller FILE GATE_REF GATE_PR_REF — a ci-gate.yml fixture
  cat > "$1" <<EOF
# uses: $SUITE/.github/workflows/ci-gate.yml@$SHA_B  (a comment, never a pin)
name: CI gate
on:
  workflow_dispatch: {}
jobs:
  gate:
    uses: $SUITE/.github/workflows/ci-gate.yml@$2 # cicd-suite ci-gate
    with:
      context: "CI / gate"
  gate-pr:
    uses: $SUITE/.github/workflows/ci-gate.yml@$3 # cicd-suite ci-gate
    with:
      context: "CI / gate"
EOF
}
pin_of() { CI_GATE_WORKFLOW="$1" bash "$script" pin; }

echo "== pin extraction"
caller "$work/ok.yml" "$SHA_A" "$SHA_A"
out="$(pin_of "$work/ok.yml" 2>&1)"
if [ "$out" = "$SHA_A" ] && pass "both jobs name $SHA_A: extracted, the commented-out $SHA_B ignored"; then :; else bad "pin extraction gave '$out'"; fi
real="$(bash "$script" pin 2>&1)"
want="$(grep -E "^[[:space:]]+uses:[[:space:]]+$SUITE/\.github/workflows/ci-gate\.yml@[0-9a-f]{40}" "$repo/.github/workflows/ci-gate.yml" | head -1 | sed -E 's/.*@([0-9a-f]{40}).*/\1/')"
if [[ "$real" =~ ^[0-9a-f]{40}$ ]] && [ "$real" = "$want" ]; then pass "the real ci-gate.yml pin is $real"; else bad "real ci-gate.yml pin: got '$real', independent grep '$want'"; fi

echo "== pin refusals"
caller "$work/mismatch.yml" "$SHA_A" "$SHA_B"
expect_rc "gate and gate-pr name different commits" 1 "$work/o1" env CI_GATE_WORKFLOW="$work/mismatch.yml" bash "$script" pin
has "$work/o1" "different suite commits" "  the refusal says why"
caller "$work/tag.yml" "main" "main"
expect_rc "a branch name is not a pin" 1 "$work/o2" env CI_GATE_WORKFLOW="$work/tag.yml" bash "$script" pin
has "$work/o2" "not a full 40-hex" "  the refusal names the rule"
caller "$work/short.yml" "${SHA_A:0:12}" "${SHA_A:0:12}"
expect_rc "an abbreviated SHA is not a pin" 1 "$work/o3" env CI_GATE_WORKFLOW="$work/short.yml" bash "$script" pin
caller "$work/upper.yml" "$(printf '%s' "$SHA_A" | tr 1 A)" "$(printf '%s' "$SHA_A" | tr 1 A)"
expect_rc "an upper-case hex string is not a pin" 1 "$work/o3b" env CI_GATE_WORKFLOW="$work/upper.yml" bash "$script" pin
sed '/^  gate-pr:/,$d' "$work/ok.yml" > "$work/nopr.yml"
expect_rc "no gate-pr job" 1 "$work/o4" env CI_GATE_WORKFLOW="$work/nopr.yml" bash "$script" pin
has "$work/o4" "gate-pr" "  the refusal names gate-pr"
sed -E 's/^(  gate:)$/  other:/' "$work/ok.yml" > "$work/nogate.yml"
expect_rc "no job named gate" 1 "$work/o5" env CI_GATE_WORKFLOW="$work/nogate.yml" bash "$script" pin
printf 'name: CI gate\non:\n  workflow_dispatch: {}\njobs:\n  gate:\n    runs-on: ubuntu-24.04\n    steps: []\n' > "$work/nosuite.yml"
expect_rc "no suite call at all" 1 "$work/o6" env CI_GATE_WORKFLOW="$work/nosuite.yml" bash "$script" pin
expect_rc "a missing workflow file" 2 "$work/o7" env CI_GATE_WORKFLOW="$work/none.yml" bash "$script" pin

echo "== deed_lint.js for the drift cases"
sha_pinned="$(sed -n -E 's/^LINT_SHA256="([0-9a-f]{64})"$/\1/p' "$script")"
lint=""
sha256f() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }
if [ -n "${CI_GATE_DEED_LINT:-}" ] && [ -r "$CI_GATE_DEED_LINT" ]; then lint="$CI_GATE_DEED_LINT"
else
  cand="${STANDARDS_DIR:-$repo/../standards}/1-formats/deed/tools/deed_lint.js"
  if [ -r "$cand" ] && [ "$(sha256f "$cand")" = "$sha_pinned" ]; then lint="$cand"; fi
fi
if [ -n "$lint" ]; then
  echo "  using local $lint (sha256 verified: $([ "$lint" = "${CI_GATE_DEED_LINT:-}" ] && echo "given by CI_GATE_DEED_LINT, not re-verified" || echo yes))"
  export CI_GATE_DEED_LINT="$lint"
else
  echo "  no verified local deed_lint.js: the script fetches the pinned one (network) and checks its sha256"
  unset CI_GATE_DEED_LINT
fi

deed="$(bash "$repo/scripts/deed-field.sh" --find "$repo")"
slug="hyperpolymath/rsr-template-repo"
export CI_GATE_REPOSITORY="$slug" CI_GATE_ROOT="$repo"
export CI_GATE_WORKFLOW="$work/ok.yml"   # the pin is not under test below
run() { env CI_GATE_DEED="$deed" CI_GATE_PROFILE_FILE="$work/profile.json" bash "$script" "$@"; }

echo "== emit"
expect_rc "emit writes the profile derived from the deed" 0 "$work/e1" bash "$script" emit --out "$work/build/ci-gate-profile/hyperpolymath/rsr-template-repo.json"
emitted="$work/build/ci-gate-profile/hyperpolymath/rsr-template-repo.json"
if [ -f "$emitted" ] && pass "  the file is at the requested path, parent directories made"; then :; else bad "  no file at $emitted"; fi
n_deed="$(grep -c '^    (check :job' "$deed")"
n_json="$(jq '.checks | length' "$emitted" 2>/dev/null || echo -1)"
if [ "$n_deed" = "$n_json" ] && [ "$n_json" -gt 0 ] && pass "  $n_json checks in the file, as many as the deed's (check …) lines"; then
    :
else
    bad "  deed has $n_deed (check …), file has $n_json"
fi
if jq -cS . "$emitted" | cmp -s - "$emitted" && pass "  the file is JCS (compact, sorted, one final newline)"; then :; else bad "  the file is not JCS"; fi
has "$work/e1" "bash scripts/validate-ci-gate-profile.sh profiles/ci-gate/hyperpolymath/rsr-template-repo.json hyperpolymath/rsr-template-repo" "  the submission steps name the suite validator"
has "$work/e1" "CI / gate FAILS CLOSED" "  the steps say CI / gate fails closed until the profile exists"
expect_rc "emit with no --out" 2 "$work/e2" bash "$script" emit
awk '$0 == "  (ci-gate" { skip = 1 } skip { if ($0 ~ /\)\)$/) skip = 0; next } { print }' "$deed" > "$work/noclause.deed"
if grep -q '^  (ci-gate$' "$work/noclause.deed"; then bad "fixture: the clause was not removed"; else pass "fixture: a copy of the deed with no (ci-gate …) clause"; fi
expect_rc "emit refuses a deed with no clause" 1 "$work/e3" env CI_GATE_DEED="$work/noclause.deed" bash "$script" emit --out "$work/never.json"
if [ ! -e "$work/never.json" ] && pass "  and writes nothing"; then :; else bad "  it wrote $work/never.json"; fi

echo "== drift (local profile, no fetch)"
cp "$emitted" "$work/profile.json"
expect_rc "profile equal to the deed" 0 "$work/d1" run check
has "$work/d1" "CI-GATE DRIFT: NONE" "  the comparator says none"
jq -c '.checks |= .[1:]' "$work/profile.json" > "$work/p-less.json"
expect_rc "a check only in the deed" 1 "$work/d2" env CI_GATE_PROFILE_FILE="$work/p-less.json" CI_GATE_DEED="$deed" bash "$script" check
has "$work/d2" "only in deed" "  it names the difference"
jq -cS '.checks += [{"job":"extra","workflow":".github/workflows/zzz.yml"}]' "$work/profile.json" > "$work/p-more.json"
expect_rc "a check only in the profile" 1 "$work/d3" env CI_GATE_PROFILE_FILE="$work/p-more.json" CI_GATE_DEED="$deed" bash "$script" check
has "$work/d3" "only in profile" "  it names the difference"
jq -cS '.repository = "hyperpolymath/other-repo"' "$work/profile.json" > "$work/p-repo.json"
expect_rc "a profile for another repository" 1 "$work/d4" env CI_GATE_PROFILE_FILE="$work/p-repo.json" CI_GATE_DEED="$deed" bash "$script" check
printf '{"checks":[' > "$work/p-bad.json"
expect_rc "a profile that is not JSON" 1 "$work/d5" env CI_GATE_PROFILE_FILE="$work/p-bad.json" CI_GATE_DEED="$deed" bash "$script" check
expect_rc "a profile file that does not exist" 2 "$work/d6" env CI_GATE_PROFILE_FILE="$work/none.json" CI_GATE_DEED="$deed" bash "$script" check
expect_rc "a deed with no (ci-gate …) clause" 1 "$work/d7" env CI_GATE_PROFILE_FILE="$work/profile.json" CI_GATE_DEED="$work/noclause.deed" bash "$script" check
expect_rc "different pins stop the check before any profile is read" 1 "$work/d8" env CI_GATE_WORKFLOW="$work/mismatch.yml" CI_GATE_PROFILE_FILE="$work/profile.json" CI_GATE_DEED="$deed" bash "$script" check
has "$work/d8" "different suite commits" "  for that reason"
expect_rc "a repository name that is not OWNER/REPO" 2 "$work/d9" env CI_GATE_REPOSITORY="not-a-slug" CI_GATE_PROFILE_FILE="$work/profile.json" CI_GATE_DEED="$deed" bash "$script" check

echo "== fetch refusals (fake curl, no network)"
mkdir -p "$work/fake"
cat > "$work/fake/curl" <<'EOF'
#!/bin/sh
# Fake curl: FAKE_CURL=404 fails as `curl --fail` does; FAKE_CURL=junk serves bytes
# that are not the pinned deed_lint.js. Writes to the --output file.
out=""
while [ $# -gt 0 ]; do case "$1" in --output) out="$2"; shift ;; esac; shift; done
case "$FAKE_CURL" in
  404) echo "curl: (22) The requested URL returned error: 404" >&2; exit 22 ;;
  junk) printf 'console.log("not the linter")\n' > "$out"; exit 0 ;;
esac
exit 1
EOF
chmod +x "$work/fake/curl"
unset CI_GATE_DEED_LINT
expect_rc "a 404 for the profile at the pinned commit" 1 "$work/f1" env PATH="$work/fake:$PATH" FAKE_CURL=404 CI_GATE_DEED="$deed" bash "$script" check
has "$work/f1" "cannot fetch" "  the refusal names the fetch"
expect_rc "a deed_lint.js with the wrong sha256 is not run" 1 "$work/f2" env PATH="$work/fake:$PATH" FAKE_CURL=junk CI_GATE_DEED="$deed" CI_GATE_PROFILE_FILE="$work/profile.json" bash "$script" check
has "$work/f2" "refusing to run it" "  the refusal says it was not run"

echo
if [ "$fails" -eq 0 ]; then echo "PASS: ci-gate-drift controls"; else echo "FAIL: $fails ci-gate-drift control(s) failed" >&2; exit 1; fi
