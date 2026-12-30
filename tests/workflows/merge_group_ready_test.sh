#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# Tests scripts/check-merge-group-ready.sh: every workflow that produces a gate-required
# check must run FOR REAL on a merge-queue commit.
#
#   1. The expression evaluator: which `if:` conditions provably skip on a merge_group event.
#   2. This tree: every workflow the deed's (ci-gate …) clause names is queue-ready, and the
#      only jobs that skip on a queue commit are the two pinned here (neither is gate-required).
#   3. Negative controls on this tree: removing merge_group from ANY of the required workflows,
#      or making a required job skip on it, fails the check. A merge_group run of a fixed
#      job therefore cannot skip-pass unnoticed.
#   4. Fixtures for each rule (R1 trigger, R2 no skip, R3 concurrency, R4 diff base), each with a
#      positive and a negative case.
#   5. The other pull_request workflows (any may become required in a minted repo): the same trigger
#      rule, the exemption list, and the two renamed repositories a `uses:`/`repository:` must not name.
#   6. Setup errors (exit 2), and that the check is wired.
#
# Usage: bash tests/workflows/merge_group_ready_test.sh      Exit: 0 pass, 1 failure
set +e
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHECK="$ROOT/scripts/check-merge-group-ready.sh"
WORK="$(mktemp -d)"
trap 'rm -rf -- "$WORK"' EXIT
pass=0
fail=0
ok() { pass=$((pass + 1)); echo "  PASS: $1"; }
bad() {
    fail=$((fail + 1))
    echo "  FAIL: $1" >&2
    # Workflow commands are only interpreted on stdout.  # NOSONAR
    echo "::error::merge_group_ready_test: $1"
}

command -v bun >/dev/null 2>&1 || { echo "merge_group_ready_test: bun is required" >&2; exit 1; }

# --- 1. the evaluator --------------------------------------------------------
echo "--- the expression evaluator (event = merge_group) ---"
eval_case() { # eval_case WANT EXPR
    local want="$1" expr="$2" got
    got="$(bash "$CHECK" --if-result "$expr" 2>&1)"
    if [ "$got" = "$want" ]; then ok "if: $expr  =>  $want"; else bad "if: $expr  wanted $want, got '$got'"; fi
}
eval_case false "github.event_name == 'pull_request'"
eval_case true "github.event_name != 'pull_request'"
eval_case true "github.event_name == 'merge_group'"
eval_case true "github.event_name == 'pull_request' || github.event_name == 'merge_group'"
eval_case false "always() && github.event_name == 'push' && github.ref == 'refs/heads/main'"
eval_case true "always()"
eval_case true "\${{ !cancelled() }}"
eval_case false "false"
eval_case unknown "github.event.pull_request.head.repo.full_name == github.repository"
eval_case true "github.event_name != 'pull_request' && (github.event_name != 'workflow_run' || github.event.workflow_run.name != 'CI gate')"
eval_case false "github.event_name == 'pull_request' && github.event.pull_request.head.repo.full_name == github.repository"
eval_case unknown "steps.checkout.outcome == 'success'"
eval_case false "!(github.event_name == 'merge_group')"
eval_case true "github.event_name == 'MERGE_GROUP'"
# && and || yield an operand, not a boolean (a reviewer's case): the selected value is what a comparison sees
eval_case true "(github.event_name == 'merge_group' && 'queue' || 'pr') == 'queue'"
eval_case false "(github.event_name == 'pull_request' && 'queue' || 'pr') == 'queue'"
eval_case true "(github.event_name == 'pull_request' && 'queue' || 'pr') == 'pr'"
eval_case true "('' || 'x') == 'x'"
eval_case false "('x' && '') == 'x'"
# numbers keep their type (a reviewer's cases): 0 is falsy, and equality coerces across types
eval_case false "github.event_name == 'merge_group' && 0"
eval_case true "github.event_name == 'merge_group' && (0 == false)"
eval_case true "github.event_name == 'merge_group' && 1"
eval_case true "(0 == '')"
eval_case false "(1 == '')"
eval_case true "(null == 0)"
eval_case false "github.event_name == 'merge_group' && null"
eval_case true "('abc' == 'ABC')"
eval_case false "('abc' == 0)"
# a falsy-or-truthy result with an unknown operand keeps what is provable
eval_case false "github.event.pull_request.draft && github.event_name == 'pull_request'"
eval_case true "github.event.pull_request.draft || github.event_name == 'merge_group'"
eval_case unknown "(github.event.pull_request.draft && 'a' || 'b') == 'a'"

# --- 2. this tree ------------------------------------------------------------
echo "--- this tree ---"
out="$(bash "$CHECK" "$ROOT" 2>&1)"
rc=$?
if [ "$rc" -eq 0 ]; then ok "every workflow the deed's ci-gate clause names is queue-ready (exit 0)"; else bad "this tree is not queue-ready (exit $rc): $(grep '^FAIL' <<<"$out" | head -3)"; fi
want_skips="ci-gate.yml:gate-pr dogfood-gate.yml:badges"
got_skips="$(sed -n 's/^SKIPS-ON-MERGE-GROUP: //p' <<<"$out")"
if [ "$got_skips" = "$want_skips" ]; then ok "the only jobs that skip on a queue commit are: $want_skips"; else bad "jobs that skip on merge_group changed: wanted '$want_skips', got '$got_skips'"; fi

# Whitespace-insensitive like check-merge-group-ready.sh (\s+ between tokens): newlines are folded to spaces first, so a deed with wrapped entries is read the way the checker reads it.
required_workflows="$(cat "$ROOT"/*_chora.deed | tr '\n' ' ' | grep -oE '\(check[[:space:]]+:job[[:space:]]+"[^"]*"[[:space:]]+:workflow[[:space:]]+"[^"]*"[[:space:]]*\)' | sed -E 's/.*:workflow[[:space:]]+"([^"]*)".*/\1/' | sort -u)"
nreq="$(grep -c . <<<"$required_workflows" || true)"
# A floor, not a count: the set comes from the suite profile, so a child that pruned workflows (10 in trope-studio, nextgen-particularity) is legitimate. Only an empty set is vacuous.
if [[ "$nreq" -ge 1 ]]; then ok "the deed names $nreq distinct required workflow files (the check is not vacuous)"; else bad "the deed names no required workflow files, so the queue-ready check would pass vacuously"; fi

# --- 3. negative controls on a copy of this tree --------------------------------
echo "--- negative controls on a copy of this tree ---"
copy_tree() { # copy_tree DIR
    mkdir -p "$1/.github"
    cp -R "$ROOT/.github/workflows" "$1/.github/workflows"
    cp "$ROOT"/*_chora.deed "$1/"
    mkdir -p "$1/.machine_readable"
    cp "$ROOT/.machine_readable/merge-group-allow.txt" "$1/.machine_readable/"
}
while IFS= read -r wf; do
    [ -n "$wf" ] || continue
    d="$WORK/ctl-$(basename "$wf")"
    copy_tree "$d"
    # delete the merge_group trigger (the key and its types line, or the bare key)
    awk '/^  merge_group:[[:space:]]*$/ { skip = 1; next } skip && /^    types:/ { skip = 0; next } { skip = 0; print }' "$d/$wf" > "$d/$wf.new" && mv "$d/$wf.new" "$d/$wf"
    if cmp -s "$d/$wf" "$ROOT/$wf"; then
        bad "control $wf: the mutation changed nothing"
        continue
    fi
    cout="$(bash "$CHECK" "$d" 2>&1)"
    crc=$?
    if [ "$crc" -eq 1 ] && grep -q "FAIL: $wf:1: no merge_group trigger" <<<"$cout"; then ok "control: $wf without merge_group is refused"; else bad "control: $wf without merge_group was NOT refused (exit $crc)"; fi
done <<<"$required_workflows"

d="$WORK/ctl-skip"
copy_tree "$d"
sed -i "s/^  lock-sync:\$/  lock-sync:\n    if: github.event_name == 'pull_request'/" "$d/.github/workflows/lock-sync-gate.yml"
cout="$(bash "$CHECK" "$d" 2>&1)"
crc=$?
if [ "$crc" -eq 1 ] && grep -q "job lock-sync produces a required check but its if:" <<<"$cout"; then ok "control: a required job with if: pull_request is refused as a skip-pass"; else bad "control: a skipping required job was NOT refused (exit $crc)"; fi

d="$WORK/ctl-nomerge-ok"
copy_tree "$d"
sed -i "s/^  lock-sync:\$/  lock-sync:\n    if: github.event_name != 'pull_request'/" "$d/.github/workflows/lock-sync-gate.yml"
cout="$(bash "$CHECK" "$d" 2>&1)"
crc=$?
if [ "$crc" -eq 0 ]; then ok "control: if: event_name != 'pull_request' still runs on a queue commit (accepted)"; else bad "control: a condition that runs on merge_group was refused (exit $crc)"; fi

# --- 4. fixtures per rule ---------------------------------------------------------
echo "--- fixtures ---"
fixture() { # fixture NAME WORKFLOW_YAML  -> dir; one required job "gate-job" in w.yml
    local d="$WORK/fx-$1"
    mkdir -p "$d/.github/workflows"
    printf '(identity)\n(ci-gate\n  (check :job "gate-job" :workflow ".github/workflows/w.yml"))\n' > "$d/fx_chora.deed"
    printf '%s\n' "$2" > "$d/.github/workflows/w.yml"
    echo "$d"
}
expect() { # expect NAME WANT_RC GREP YAML
    local d out rc
    d="$(fixture "$1" "$4")"
    out="$(bash "$CHECK" "$d" 2>&1)"
    rc=$?
    if [ "$rc" -eq "$2" ] && { [ -z "$3" ] || grep -qE -- "$3" <<<"$out"; }; then ok "$1"; else bad "$1 (wanted exit $2 matching /$3/, got exit $rc: $(grep -E '^FAIL' <<<"$out" | head -2))"; fi
}

BASE_ON=$'name: W\non:\n  pull_request:\n  merge_group:\n    types: [checks_requested]\njobs:\n  gate-job:\n    runs-on: ubuntu-24.04\n    steps:\n      - run: true'
expect "R1 ok: merge_group with checks_requested" 0 "" "$BASE_ON"
expect "R1 ok: bare merge_group key" 0 "" $'name: W\non:\n  pull_request:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R1 ok: list form on: [pull_request, merge_group]" 0 "" $'name: W\non: [pull_request, merge_group]\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R1 bad: no merge_group" 1 "no merge_group trigger" $'name: W\non:\n  pull_request:\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R1 bad: types without checks_requested" 1 "lacks checks_requested" $'name: W\non:\n  merge_group:\n    types: [destroyed]\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R1 bad: a paths filter on merge_group" 1 "paths filter" $'name: W\non:\n  merge_group:\n    paths: ["src/**"]\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R1 bad: a branches filter on merge_group" 1 "branches filter" $'name: W\non:\n  merge_group:\n    branches: [main]\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R2 bad: required job if: pull_request" 1 "report[s]? as passing|reports as passing" $'name: W\non:\n  pull_request:\n  merge_group:\njobs:\n  gate-job:\n    if: github.event_name == \'pull_request\'\n    runs-on: x\n    steps:\n      - run: true'
expect "R2 bad: required job if: push to main only" 1 "its if:" $'name: W\non:\n  push:\n  merge_group:\njobs:\n  gate-job:\n    if: always() && github.event_name == \'push\'\n    runs-on: x\n    steps:\n      - run: true'
expect "R2 bad: required job needs a job that skips" 1 "needs prep, which is skipped" $'name: W\non:\n  pull_request:\n  merge_group:\njobs:\n  prep:\n    if: github.event_name == \'pull_request\'\n    runs-on: x\n    steps:\n      - run: true\n  gate-job:\n    needs: prep\n    runs-on: x\n    steps:\n      - run: true'
expect "R2 ok: a needed job that skips, but the required job has always()" 0 "" $'name: W\non:\n  pull_request:\n  merge_group:\njobs:\n  prep:\n    if: github.event_name == \'pull_request\'\n    runs-on: x\n    steps:\n      - run: true\n  gate-job:\n    needs: prep\n    if: always()\n    runs-on: x\n    steps:\n      - run: true'
expect "R2 ok: if names both pull_request and merge_group" 0 "" $'name: W\non:\n  pull_request:\n  merge_group:\njobs:\n  gate-job:\n    if: github.event_name == \'pull_request\' || github.event_name == \'merge_group\'\n    runs-on: x\n    steps:\n      - run: true'
expect "R2 ok: an unprovable if: is not reported" 0 "" $'name: W\non:\n  pull_request:\n  merge_group:\njobs:\n  gate-job:\n    if: github.event.pull_request.draft == false\n    runs-on: x\n    steps:\n      - run: true'
expect "R2 note: a non-required job that skips is listed, not failed" 0 "SKIPS-ON-MERGE-GROUP: w.yml:extra" $'name: W\non:\n  pull_request:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true\n  extra:\n    if: github.event_name == \'push\'\n    runs-on: x\n    steps:\n      - run: true'
expect "R2 bad: the required job does not exist" 1 "no job produces" $'name: W\non:\n  merge_group:\njobs:\n  other:\n    runs-on: x\n    steps:\n      - run: true'
# two required checks from one workflow: each needs its own job (a reviewer's case)
two_checks() { # two_checks NAME WANT_RC GREP YAML
    local d="$WORK/fx-$1"
    mkdir -p "$d/.github/workflows"
    printf '(identity)\n(ci-gate\n  (check :job "job-a" :workflow ".github/workflows/w.yml")\n  (check :job "job-b" :workflow ".github/workflows/w.yml"))\n' > "$d/fx_chora.deed"
    printf '%s\n' "$4" > "$d/.github/workflows/w.yml"
    local out rc
    out="$(bash "$CHECK" "$d" 2>&1)"
    rc=$?
    if [ "$rc" -eq "$2" ] && { [ -z "$3" ] || grep -qE -- "$3" <<<"$out"; }; then ok "$1"; else bad "$1 (wanted exit $2 matching /$3/, got exit $rc: $(grep -E '^FAIL' <<<"$out" | head -2))"; fi
}
two_checks "R2 ok: both required checks have a job" 0 "" $'name: W\non:\n  merge_group:\njobs:\n  job-a:\n    runs-on: x\n    steps:\n      - run: true\n  job-b:\n    runs-on: x\n    steps:\n      - run: true'
two_checks "R2 bad: one of two required checks has no job" 1 'no job produces the required check "job-b"' $'name: W\non:\n  merge_group:\njobs:\n  job-a:\n    runs-on: x\n    steps:\n      - run: true'
two_checks "R2 bad: one of two required jobs skips on a queue commit" 1 'job job-b produces a required check but its if:' $'name: W\non:\n  merge_group:\njobs:\n  job-a:\n    runs-on: x\n    steps:\n      - run: true\n  job-b:\n    if: github.event_name == \'pull_request\'\n    runs-on: x\n    steps:\n      - run: true'
expect "R3 bad: concurrency keyed on head_ref" 1 "keyed on a pull_request-only value" $'name: W\non:\n  merge_group:\nconcurrency:\n  group: ${{ github.workflow }}-${{ github.head_ref }}\n  cancel-in-progress: true\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R3 bad: concurrency keyed on the PR number" 1 "keyed on a pull_request-only value" $'name: W\non:\n  merge_group:\nconcurrency:\n  group: pr-${{ github.event.pull_request.number }}\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R3 ok: head_ref with a github.run_id fallback" 0 "" $'name: W\non:\n  merge_group:\nconcurrency:\n  group: ${{ github.head_ref || github.run_id }}\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R3 ok: head_ref with a github.ref_name fallback (the queue branch name is unique)" 0 "" $'name: W\non:\n  merge_group:\nconcurrency:\n  group: ${{ github.workflow }}-${{ github.head_ref || github.ref_name }}\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R3 ok: keyed on github.ref" 0 "" $'name: W\non:\n  merge_group:\nconcurrency:\n  group: ${{ github.workflow }}-${{ github.ref }}\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: true'
expect "R4 bad: a diff base from pull_request.base.sha alone" 1 "no merge_group.base_sha" $'name: W\non:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    env:\n      BASE: ${{ github.event.pull_request.base.sha }}\n    steps:\n      - run: git diff "$BASE"..HEAD'
expect "R4 bad: a diff base from github.base_ref alone" 1 "no merge_group.base_sha" $'name: W\non:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      - run: git diff ${{ github.base_ref }}..HEAD'
expect "R4 ok: base with a merge_group alternative on the same line" 0 "" $'name: W\non:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    env:\n      BASE: ${{ github.event.pull_request.base.sha || github.event.merge_group.base_sha }}\n    steps:\n      - run: true'
expect "R4 ok: base beside a merge_group value in the same env block" 0 "" $'name: W\non:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    env:\n      PR_BASE: ${{ github.event.pull_request.base.sha }}\n      MG_BASE: ${{ github.event.merge_group.base_sha }}\n    steps:\n      - run: true'
expect "R4 bad: pull_request.head.sha with no fallback" 1 "no github.sha fallback" $'name: W\non:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    env:\n      HEAD: ${{ github.event.pull_request.head.sha }}\n    steps:\n      - run: true'
expect "R4 ok: pull_request.head.sha || github.sha" 0 "" $'name: W\non:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    env:\n      HEAD: ${{ github.event.pull_request.head.sha || github.sha }}\n    steps:\n      - run: true'
expect "R4 ok: a commented-out pull_request base is not code" 0 "" $'name: W\non:\n  merge_group:\njobs:\n  gate-job:\n    runs-on: x\n    steps:\n      # BASE=${{ github.event.pull_request.base.sha }}\n      - run: true'

# --- 5. every other pull_request workflow, the exemption list, the renames -------------------
echo "--- the other pull_request workflows ---"
pr_workflows="$(cd "$ROOT/.github/workflows" && for f in *.yml; do
    if awk '/^on:/{p=1;next} p&&/^[a-z]/{p=0} p' "$f" | grep -qE '^  pull_request(_target)?:|^on:.*pull_request'; then echo ".github/workflows/$f"; fi
done)"
others="$(grep -vxF "$required_workflows" <<<"$pr_workflows")"
nothers="$(grep -c . <<<"$others")"
if [ "$nothers" -ge 18 ]; then ok "$nothers further pull_request workflows are in scope"; else bad "expected at least 18 further pull_request workflows, found $nothers"; fi
allowed="$(awk 'NF && $1 !~ /^#/ {print ".github/workflows/" $1}' "$ROOT/.machine_readable/merge-group-allow.txt" | sort)"
want_allowed=$'.github/workflows/dependabot-automerge.yml\n.github/workflows/proven-lock-gate.yml'
if [ "$allowed" = "$want_allowed" ]; then ok "the only PR-only workflows are the two listed with a reason"; else bad "the exemption list changed: '$allowed'"; fi
while IFS= read -r wf; do
    [ -n "$wf" ] || continue
    grep -qxF "$wf" <<<"$allowed" && continue
    if grep -qE '^  merge_group:' "$ROOT/$wf"; then ok "$wf triggers on merge_group"; else bad "$wf runs on pull_request without merge_group"; fi
    d="$WORK/ctlo-$(basename "$wf")"
    copy_tree "$d"
    awk '/^  merge_group:[[:space:]]*$/ { skip = 1; next } skip && /^    types:/ { skip = 0; next } { skip = 0; print }' "$d/$wf" > "$d/$wf.new" && mv "$d/$wf.new" "$d/$wf"
    cout="$(bash "$CHECK" "$d" 2>&1)"
    crc=$?
    if [ "$crc" -eq 1 ] && grep -q "FAIL: $wf:1: runs on pull_request but has no merge_group trigger" <<<"$cout"; then ok "control: $wf without merge_group is refused"; else bad "control: $wf without merge_group was NOT refused (exit $crc)"; fi
done <<<"$others"

# exemption list rules, on a copy of this tree
allow_case() { # allow_case NAME WANT_RC GREP  (the allowlist is whatever is on stdin)
    local d="$WORK/al-$1" out rc
    copy_tree "$d"
    cat > "$d/.machine_readable/merge-group-allow.txt"
    out="$(bash "$CHECK" "$d" 2>&1)"
    rc=$?
    if [ "$rc" -eq "$2" ] && grep -qE -- "$3" <<<"$out"; then ok "$1"; else bad "$1 (wanted exit $2 matching /$3/, got $rc: $(grep -E '^FAIL' <<<"$out" | head -2))"; fi
}
allow_case "an exemption without a reason is refused" 1 'the reason is mandatory' <<<'dependabot-automerge.yml'
allow_case "an entry for a workflow that has merge_group is stale" 1 'now triggers on merge_group: remove the stale entry' <<<$'dependabot-automerge.yml PR-only automation\nproven-lock-gate.yml stamped\nquality.yml because'
allow_case "a gate-required workflow cannot be exempted" 1 'now triggers on merge_group|cannot be exempted' <<<$'dependabot-automerge.yml PR-only automation\nproven-lock-gate.yml stamped\nsquabble.yml because'
allow_case "dropping an exemption makes the PR-only workflow fail" 1 'dependabot-automerge.yml:1: runs on pull_request but has no merge_group trigger' <<<'proven-lock-gate.yml stamped'

# the renames: a uses: or repository: must not name a repository that moved
echo "--- renamed repositories ---"
# The two moved names are assembled from parts so this file does not itself name the old standards owner.
moved_owner=hyperpolymath
moved_std=standards
moved_re="^[^#]*(uses|repository):[[:space:]]*\"?${moved_owner}/(cicd-suite|${moved_std})([/@\"[:space:]]|\$)"
old_refs="$(grep -rnE "$moved_re" "$ROOT/.github/workflows"/*.yml || true)"
if [ -z "$old_refs" ]; then ok "no workflow names a renamed repository (the old suite name or the old standards owner) in uses: or repository:"; else bad "a renamed repository is still named: $old_refs"; fi
if grep -qE '^\s+repository: hyperpolymath/proven-cicd-and-workflows$' "$ROOT/.github/workflows/main-estate-audit.yml"; then ok "main-estate-audit.yml checks out hyperpolymath/proven-cicd-and-workflows"; else bad "main-estate-audit.yml does not name the renamed suite repository"; fi
d="$WORK/ctl-rename"; mkdir -p "$d"; cp "$ROOT/.github/workflows/main-estate-audit.yml" "$d/w.yml"
sed -i 's|repository: hyperpolymath/proven-cicd-and-workflows|repository: hyperpolymath/cicd-suite|' "$d/w.yml"
if grep -qE "$moved_re" "$d/w.yml"; then ok "control: the old suite name is detected"; else bad "control: the old suite name was not detected"; fi

# no argument: the documented default is the current directory
out="$(cd "$ROOT" && bash scripts/check-merge-group-ready.sh 2>&1)"
rc=$?
if [ "$rc" -eq 0 ] && grep -q "every gate-required workflow runs for real" <<<"$out"; then ok "with no argument the check runs on the current directory"; else bad "with no argument the check did not run on the current directory (exit $rc): $(head -2 <<<"$out")"; fi

# --- 6. setup errors --------------------------------------------------------------
echo "--- setup errors ---"
setup_error() { # setup_error DESC DIR
    bash "$CHECK" "$2" >/dev/null 2>&1
    local rc=$?
    if [ "$rc" -eq 2 ]; then ok "$1 is exit 2"; else bad "$1 was exit $rc, not 2"; fi
}
setup_error "a missing repo directory" "$WORK/does-not-exist"
mkdir -p "$WORK/nodeed/.github/workflows"
setup_error "no deed" "$WORK/nodeed"
mkdir -p "$WORK/nogate/.github/workflows"
printf '(identity)\n' > "$WORK/nogate/x_chora.deed"
setup_error "a deed with no ci-gate clause" "$WORK/nogate"

# --- 7. wired ----------------------------------------------------------------------
echo "--- wired ---"
if grep -q 'tests/workflows/merge_group_ready_test.sh' "$ROOT/.github/workflows/estate-rules.yml" && grep -q 'scripts/check-merge-group-ready.sh' "$ROOT/.github/workflows/estate-rules.yml"; then
    ok "estate-rules.yml runs the check and its test"
else
    bad "estate-rules.yml does not run both the check and its test"
fi

echo
echo "merge_group_ready_test: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
