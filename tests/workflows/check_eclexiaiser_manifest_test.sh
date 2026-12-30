#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# check_eclexiaiser_manifest_test.sh — scripts/check-eclexiaiser-manifest.sh fails CLOSED.
#
# The eclexiaiser workflows used to test a ROOT eclexiaiser.toml that moved to
# .machine_readable/configs/, found nothing and exited 0: a vacuous pass. Owner ruling 2026-12-08:
# validate the real path; a missing manifest FAILS unless the repo deed declares it removed in
# (variant (paths :removed …)), in which case the step prints an explicit SKIP, never a pass.
#
# The script reads the declaration through scripts/deed-field.sh, which uses awk, so every case runs
# under BOTH gawk and mawk (a shim directory puts each first on PATH as `awk`); a missing awk flavour is
# a FAILURE of this test, not a skip.
#
# Cases (each under each awk): valid -> pass; present but invalid (no [project], no name, no function)
# -> fail; absent and undeclared -> FAIL; absent and declared removed -> explicit SKIP; absent and the
# deed names another path -> FAIL; absent and no readable deed -> FAIL; present AND declared removed ->
# FAIL; a directory declaration (entry ending in /) that holds the manifest declares it, as
# check-mint-drift.sh reads it: the configs directory or an ancestor -> SKIP, a near-miss directory or
# a bare name without / -> FAIL, present under it -> FAIL, a more specific :diverged or :added entry for
# the manifest outranks the directory -> FAIL; the real tree (the template: pass on the real file; a mint
# that pruned it: the declared SKIP);
# the workflows and scorecards call the shared script and no longer test a root file.
#
# Usage: bash tests/workflows/check_eclexiaiser_manifest_test.sh   Exit: 0 all hold | 1 a case failed
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CHECK="$REPO/scripts/check-eclexiaiser-manifest.sh"
WORK="$(mktemp -d)"
trap 'case "$WORK" in /*) [[ -d "$WORK" ]] && rm -rf -- "$WORK" ;; esac' EXIT
fails=0; n=0
ok()  { n=$((n+1)); printf '  PASS  %s\n' "$1"; }
bad() { n=$((n+1)); fails=$((fails+1)); printf '  FAIL  %s\n' "$1" >&2; }
REL=.machine_readable/configs/eclexiaiser.toml

# awk shims: gawk and mawk, each as `awk` first on PATH. Both must exist.
mkdir -p "$WORK/awk-gawk" "$WORK/awk-mawk"
for flavour in gawk mawk; do
    p="$(command -v "$flavour" 2>/dev/null)" || { echo "FAIL: $flavour is not installed; both awks are required (not skipping)" >&2; exit 1; }
    ln -s "$p" "$WORK/awk-$flavour/awk"
done

VALID='[project]
name = "demo"

[[functions]]
name = "build"
source = "src/x.zig"
'
# fixture NAME MANIFEST(text|-) DEED(text|-) — a repo with an optional manifest and an optional deed.
fixture() {
    local d="$WORK/fx-$1"; rm -rf "$d"; mkdir -p "$d"
    if [[ "$2" != - ]]; then mkdir -p "$d/.machine_readable/configs"; printf '%s' "$2" > "$d/$REL"; fi
    if [[ "$3" != - ]]; then printf '%s' "$3" > "$d/fixture_chora.deed"; fi
    printf '%s' "$d"
}
deed_removing() { printf '(repo-deed\n  :schema-version "1.0.0"\n  (variant\n    (paths\n      :removed (%s))))\n' "$1"; }
# deed_paths SECTION LIST SECTION LIST — a deed with two (variant (paths …)) sections.
deed_paths() { printf '(repo-deed\n  :schema-version "1.0.0"\n  (variant\n    (paths\n      :%s (%s)\n      :%s (%s))))\n' "$1" "$2" "$3" "$4"; }

# run FLAVOUR DIR [ARGS…] — sets OUT (stdout+stderr) and RC.
run() { local fl="$1" dir="$2"; shift 2; OUT="$(PATH="$WORK/awk-$fl:$PATH" bash "$CHECK" "$@" "$dir" 2>&1)"; RC=$?; }
expect() { # LABEL WANT_RC WANT_STATUS [TEXT_ERE]
    local label="$1" wrc="$2" wst="$3" re="${4:-}" st
    st="$(PATH="$WORK/awk-$FL:$PATH" bash "$CHECK" --status "$DIR" 2>&1)"
    if [[ "$RC" -eq "$wrc" && "$st" == "$wst" ]] && { [[ -z "$re" ]] || grep -Eq -- "$re" <<<"$OUT"; }; then ok "[$FL] $label"
    else bad "[$FL] $label (wanted rc $wrc status $wst${re:+ and /$re/}; got rc $RC status $st; output: $(tr '\n' '|' <<<"$OUT" | cut -c1-200))"; fi
}

for FL in gawk mawk; do
    DIR=$(fixture valid "$VALID" -);                          run "$FL" "$DIR"; expect "a valid manifest passes (no deed needed)" 0 valid '^Valid: '
    DIR=$(fixture no-project 'name = "demo"
[[functions]]
' -);                                                          run "$FL" "$DIR"; expect "a manifest without [project] FAILS" 1 invalid '\[project\] section is required'
    DIR=$(fixture no-name '[project]
[[functions]]
' -);                                                          run "$FL" "$DIR"; expect "a manifest without a name FAILS" 1 invalid 'a non-empty name is required'
    DIR=$(fixture empty-name '[project]
name = ""
[[functions]]
' -);                                                          run "$FL" "$DIR"; expect "a manifest with an empty name FAILS" 1 invalid 'a non-empty name is required'
    DIR=$(fixture no-functions '[project]
name = "demo"
' -);                                                          run "$FL" "$DIR"; expect "a manifest without a [[functions]] entry FAILS" 1 invalid 'at least one \[\[functions\]\]'
    DIR=$(fixture absent-undeclared - "$(deed_removing '"docs/x.adoc"')"); run "$FL" "$DIR"; expect "ABSENT and undeclared FAILS (never a vacuous exit 0)" 1 absent 'absent and this repository does not declare it removed'
    DIR=$(fixture absent-no-variant - '(repo-deed
  :schema-version "1.0.0")
');                                                            run "$FL" "$DIR"; expect "absent, and the deed has no (variant) at all: FAILS" 1 absent
    DIR=$(fixture absent-no-deed - -);                        run "$FL" "$DIR"; expect "absent and no readable deed: FAILS (nothing can be declared)" 1 absent
    DIR=$(fixture absent-declared - "$(deed_removing '"docs/x.adoc" ".machine_readable/configs/eclexiaiser.toml"')"); run "$FL" "$DIR"
    expect "absent and declared removed: an explicit SKIP naming the declaration, exit 0" 0 declared-removed '^SKIP: .*declares it removed in \(variant \(paths :removed\)\).*NOT a pass'
    DIR=$(fixture other-path - "$(deed_removing '".machine_readable/configs/eclexiaiser.toml.bak" "eclexiaiser.toml"')"); run "$FL" "$DIR"; expect "a deed naming only other paths (a near miss) does not declare it: FAILS" 1 absent
    DIR=$(fixture contradiction "$VALID" "$(deed_removing '".machine_readable/configs/eclexiaiser.toml"')"); run "$FL" "$DIR"; expect "present AND declared removed is a contradiction: FAILS" 1 contradiction 'declares it removed'
    # Directory declarations, as check-mint-drift.sh --write-paths emits them (Codex review of
    # catachresis-colloquium/Cytoville#44): the rule is the drift gate's, most specific entry wins.
    DIR=$(fixture dir-removed - "$(deed_removing '".machine_readable/configs/"')"); run "$FL" "$DIR"
    expect "absent and its directory declared removed (configs/): the explicit SKIP" 0 declared-removed '^SKIP: '
    DIR=$(fixture ancestor-removed - "$(deed_removing '".machine_readable/"')"); run "$FL" "$DIR"
    expect "absent and an ancestor directory declared removed: the explicit SKIP" 0 declared-removed '^SKIP: '
    DIR=$(fixture dir-near-miss - "$(deed_removing '".machine_readable/config/" ".machine_readable/configs.bak/"')"); run "$FL" "$DIR"
    expect "a near-miss directory does not declare it: FAILS" 1 absent
    DIR=$(fixture dir-no-slash - "$(deed_removing '".machine_readable/configs"')"); run "$FL" "$DIR"
    expect "a directory name without the trailing / is an exact path, not a directory: FAILS" 1 absent
    DIR=$(fixture dir-contradiction "$VALID" "$(deed_removing '".machine_readable/configs/"')"); run "$FL" "$DIR"
    expect "present under a directory declared removed is a contradiction: FAILS" 1 contradiction 'declares it removed'
    DIR=$(fixture dir-outranked - "$(deed_paths removed '".machine_readable/configs/"' diverged '".machine_readable/configs/eclexiaiser.toml"')"); run "$FL" "$DIR"
    expect "a more specific :diverged entry outranks the removed directory: absent FAILS" 1 absent
    DIR=$(fixture dir-added - "$(deed_paths removed '".machine_readable/"' added '".machine_readable/configs/"')"); run "$FL" "$DIR"
    expect "a more specific :added directory outranks the removed ancestor: absent FAILS" 1 absent
    # a ROOT manifest is not the manifest: the old workflows passed on it, this script does not look at it
    DIR=$(fixture root-only - "$(deed_removing '"docs/x.adoc"')"); printf '%s' "$VALID" > "$DIR/eclexiaiser.toml"; run "$FL" "$DIR"; expect "a manifest at the repo ROOT is not the manifest: absent FAILS" 1 absent
done

# $GITHUB_OUTPUT: the status word is written for the workflow's summary step
DIR=$(fixture out-valid "$VALID" -); : > "$WORK/gho"
GITHUB_OUTPUT="$WORK/gho" bash "$CHECK" "$DIR" >/dev/null 2>&1
if [[ "$(cat "$WORK/gho")" == "status=valid" ]]; then ok "status=valid is written to \$GITHUB_OUTPUT"; else bad "\$GITHUB_OUTPUT holds: $(cat "$WORK/gho")"; fi
DIR=$(fixture out-absent - -); : > "$WORK/gho"
GITHUB_OUTPUT="$WORK/gho" bash "$CHECK" "$DIR" >/dev/null 2>&1
if [[ "$(cat "$WORK/gho")" == "status=absent" ]]; then ok "status=absent is written to \$GITHUB_OUTPUT"; else bad "\$GITHUB_OUTPUT holds: $(cat "$WORK/gho")"; fi
# --status never fails the caller (a scorecard must not die on it), whatever the state
DIR=$(fixture st-absent - -); bash "$CHECK" --status "$DIR" >/dev/null 2>&1; rc=$?
if [[ "$rc" -eq 0 ]]; then ok "--status exits 0 even for an absent manifest (it only reports)"; else bad "--status exited $rc"; fi
# usage error
bash "$CHECK" "$WORK/does-not-exist" >/dev/null 2>&1; rc=$?
if [[ "$rc" -eq 2 ]]; then ok "an unreadable REPO is a usage error (exit 2)"; else bad "wanted exit 2, got $rc"; fi

# This very tree, under both awks. The template carries the manifest and must pass on the real file; a
# child that pruned it at mint carries the declaration instead and must report the declared SKIP.
for FL in gawk mawk; do
    DIR="$REPO"; run "$FL" "$DIR"
    if [[ -f "$REPO/$REL" ]]; then expect "this tree has the real manifest: it passes on the real file" 0 valid '^Valid: '
    else expect "this tree has no manifest and its deed declares the removal: the explicit SKIP" 0 declared-removed '^SKIP: '; fi
done

# Wiring: both workflows and both scorecards use the shared script, none tests a root file, and the
# steps are not allowed to swallow a failure.
for wf in eclexiaiser-validate dogfood-gate; do
    f="$REPO/.github/workflows/$wf.yml"
    if grep -q 'run: bash scripts/check-eclexiaiser-manifest.sh \.$' "$f" && ! grep -qE '\[ ! -f "eclexiaiser\.toml" \]|\[ -f "eclexiaiser\.toml" \]' "$f"; then ok "$wf.yml runs the shared check and no longer tests a root eclexiaiser.toml"
    else bad "$wf.yml does not run the shared check, or still tests a root file"; fi
done
for wf in dogfood-gate dogfood-summary; do
    f="$REPO/.github/workflows/$wf.yml"
    if grep -q 'check-eclexiaiser-manifest.sh --status' "$f" && grep -q 'not applicable (declared removed)' "$f"; then ok "$wf.yml's scorecard scores from the shared check and shows 'not applicable (declared removed)'"
    else bad "$wf.yml's scorecard does not use the shared check"; fi
done
if ! grep -nE 'continue-on-error|exit 0' "$REPO/.github/workflows/eclexiaiser-validate.yml" | grep -v '^\s*#' | grep -q .; then ok "eclexiaiser-validate.yml has no continue-on-error and no 'exit 0' to hide a failure behind"
else bad "eclexiaiser-validate.yml can swallow a failure"; fi
# Control: the wiring checks see a regression back to the vacuous step
sed 's#run: bash scripts/check-eclexiaiser-manifest.sh \.#run: if [ ! -f "eclexiaiser.toml" ]; then exit 0; fi#' "$REPO/.github/workflows/eclexiaiser-validate.yml" > "$WORK/regressed.yml"
if grep -q 'run: bash scripts/check-eclexiaiser-manifest.sh \.$' "$WORK/regressed.yml" || ! grep -qE '\[ ! -f "eclexiaiser\.toml" \]' "$WORK/regressed.yml"; then bad "control: a regressed workflow was not seen as regressed"
else ok "control: a workflow regressed to the root-file vacuous step is seen"; fi

echo ""
if [[ "$fails" -eq 0 ]]; then echo "check_eclexiaiser_manifest_test: $n checks passed"; exit 0; fi
echo "check_eclexiaiser_manifest_test: $fails of $n checks FAILED" >&2; exit 1
