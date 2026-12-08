#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# docs_mint_test.sh — e2e: `just repo-init docs` prunes a documentation-only repository
# at mint, declares everything it removed, and keeps the machinery wired to real checks.
#
# Owner ruling 2026-12-07 (prune at mint for docs repos). `just quality` accepts an N/A
# verb only for a repository that declares :archetype "docs" and holds no code
# (scripts/quality-policy.sh). A repo minted without this archetype carries the
# template's Zig/Idris2 ABI/FFI seam and sample ABI proofs, so it failed that claim on
# day one. This test mints the REAL recipe twice (the docs archetype, and a plain mint as
# the control that nothing was pruned) and asserts, each with a control beside it:
#
#   1. the seam, the sample ABI proofs and archetypes/ are gone from the docs mint, and the
#      deed's (variant (paths :removed)) names each of them;
#   2. the proof MANIFEST keeps only the Coaptation row; PROOF-NEEDS retires the rows of
#      the removed proofs (claims nothing proven, names no removed path in a row);
#   3. check-mint-drift passes, and FAILS once the declaration is edited out (control);
#   4. check-root-shape passes;
#   5. the deed declares :archetype "docs" and the two machinery workspaces, and each
#      workspace verb really runs its command (typed PROVISION-RESULT outcome=override,
#      log asserted) and FAILS when the code it checks is broken (control);
#   6. a plain (library) mint keeps src/interface/, the sample ABI proofs, and every
#      MANIFEST row, and declares no workspace.
# The Coaptation proof leg needs idris2: when it is absent the leg is reported NOT RUN, loudly
# (never a pass), and the control that it fails closed without idris2 still runs.
#
# Needs just, rustc, nickel, yq (mikefarah, KYAML-capable), uuidgen, bun and git. A missing
# one is a FAIL, never a skip. Network-free but for the pinned deed parser the gates fetch
# (DEED_LINT / STANDARDS_DIR name a local one).
#
# Usage: bash tests/e2e/docs_mint_test.sh [--keep]
set -uo pipefail
repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

if [ ! -d "$repo/archetypes/docs" ]; then
    echo "Self-skipping: archetypes/docs not found (repo is already instantiated)."
    exit 0
fi

work="$(mktemp -d)"
if [ "${1:-}" = "--keep" ]; then echo "keeping $work"; else trap 'rm -rf -- "$work"' EXIT; fi

pass=0; failed=0
ok()  { pass=$((pass + 1)); echo "  PASS: $*"; }
bad() { failed=$((failed + 1)); echo "  FAIL: $*" >&2; }
# yes DESC CMD... : ok if CMD succeeds, else bad.   no DESC CMD... : ok if CMD fails, else bad.
yes() { local d="$1"; shift; if "$@"; then ok "$d"; else bad "$d"; fi; }
no()  { local d="$1"; shift; if "$@"; then bad "$d"; else ok "$d"; fi; }
g() { git -c user.name=fixture -c user.email=fixture@example.org -c commit.gpgsign=false "$@"; }

for tool in just rustc nickel yq uuidgen bun git; do
    command -v "$tool" >/dev/null 2>&1 || { echo "FAIL: $tool is required to run a real mint (not skipping)" >&2; exit 1; }
done

# ── the template under test: this checkout's tree, committed, with its own history ──
T="$work/template"
mkdir -p "$T"
(cd "$repo" && git ls-files -z --cached --others --exclude-standard \
    | while IFS= read -r -d '' p; do if [ -e "$p" ] || [ -L "$p" ]; then printf '%s\0' "$p"; fi; done \
    | tar --null -T - -cf -) | tar -xf - -C "$T" || { echo "FAIL: cannot snapshot the template" >&2; exit 1; }
if ! { g -C "$T" init -qb main && g -C "$T" add -A && g -C "$T" commit -qm "template under test"; }; then
    echo "FAIL: cannot commit the snapshot" >&2; exit 1
fi

# mint NAME [ARCHETYPE] — mint the template into $work/NAME (a fresh clone-like checkout).
mint() {
    local name="$1" arch="${2:-}" dir="$work/$1"
    mkdir -p "$dir"
    g -C "$T" checkout-index -a --prefix="$dir/" || return 1
    g -C "$dir" init -qb main && g -C "$dir" add -A && g -C "$dir" commit -qm "Initial commit" || return 1
    g -C "$dir" remote add origin https://github.com/hyperpolymath/mintcheck.git
    (cd "$dir" && OWNER=hyperpolymath REPO=mintcheck PROJECT_NAME=MintCheck \
        RSR_TEMPLATE_URL="$T" RSR_NON_INTERACTIVE=1 RSR_MINT_TOOL_CACHE="$work/tools" \
        AUTHOR="Fixture Author" AUTHOR_EMAIL=fixture@example.org PROJECT_DESCRIPTION="docs mint control" \
        just repo-init ${arch:+"$arch"} </dev/null) > "$work/$name.mint.log" 2>&1
}

echo "── mint: docs archetype ──"
if mint docs docs; then ok "just repo-init docs completes"; else bad "just repo-init docs failed (see $work/docs.mint.log)"; tail -15 "$work/docs.mint.log" >&2; exit 1; fi
D="$work/docs"
echo "── mint: plain (the control that nothing is pruned) ──"
if mint plain; then ok "just repo-init (plain) completes"; else bad "plain mint failed"; tail -15 "$work/plain.mint.log" >&2; exit 1; fi
P="$work/plain"

deed="$D/mintcheck_chora.deed"
removed_of() { (cd "$1" && bash scripts/deed-field.sh --list "$1/mintcheck_chora.deed" variant/paths removed 2>/dev/null); }
removed="$(removed_of "$D")"
has_line() { grep -Fxq -- "$1" <<<"$2"; }

echo "── 1. removals, and their declaration ──"
for path in src/interface verification/proofs/idris2/Types.idr verification/proofs/idris2/ABI archetypes archetypes/julia-library; do
    no "docs mint has no $path" test -e "$D/$path"
done
for path in src/interface/ verification/proofs/idris2/Types.idr verification/proofs/idris2/ABI/ archetypes/; do
    yes "deed (variant (paths :removed)) names $path" has_line "$path" "$removed"
done
for path in src/interface verification/proofs/idris2/Types.idr verification/proofs/idris2/ABI; do
    yes "control: plain mint keeps $path (a library mint is unchanged)" test -e "$P/$path"
done
no "control: plain mint does not declare the seam removed" has_line "src/interface/" "$(removed_of "$P")"

echo "── 2. proof records ──"
man="$D/verification/proofs/idris2/MANIFEST"
rows="$(grep -vE '^[[:space:]]*(#|$)' "$man")"
coapt_only() { [ "$(printf '%s\n' "$rows" | wc -l)" -eq 1 ] && grep -Fq '.machine_readable/coaptation/core|Coaptation.idr|gated|' <<<"$rows"; }
yes "MANIFEST keeps exactly the Coaptation row" coapt_only
plain_rows() { [ "$(grep -vcE '^[[:space:]]*(#|$)' "$P/verification/proofs/idris2/MANIFEST")" -eq 10 ]; }
yes "control: plain MANIFEST keeps all 10 rows" plain_rows
pn="$D/docs/status/PROOF-NEEDS.adoc"
retired_rows() { [ "$(grep -c '| Retired | retired with the module (removed at mint, declared in (variant (paths :removed)))$' "$pn")" -eq 6 ]; }
yes "PROOF-NEEDS retires the 6 rows of the removed proofs" retired_rows
row_names_removed() { grep -qE '^\| (ABI|TP)-[0-9]+ .*(verification/proofs/idris2/(ABI|Types)|src/interface)' "$pn"; }
no "no PROOF-NEEDS row names a removed path" row_names_removed
tp2_needed() { grep -E '^\| TP-2 ' "$pn" | grep -Fq 'Needed'; }
yes "control: a row whose file survives (TP-2) is untouched" tp2_needed
plain_retired() { grep -q '| Retired |' "$P/docs/status/PROOF-NEEDS.adoc"; }
no "control: plain mint retires nothing" plain_retired
ps_empty() { grep -Fq 'No claims yet' "$D/docs/status/PROOF-STATUS.adoc"; }
yes "PROOF-STATUS claims nothing (the empty-claims row stands)" ps_empty

echo "── 3. drift ──"
drift() { (cd "$D" && RSR_MINT_TOOL_CACHE="$work/tools" bash scripts/check-mint-drift.sh "$T") > "$work/drift2.log" 2>&1; }
if drift; then ok "check-mint-drift passes on the docs mint"; else bad "check-mint-drift failed on the docs mint"; tail -8 "$work/drift2.log" >&2; fi
# Control 1: the :archetype "docs" declaration is a mint product; editing it out is a divergence the
# replay names (the file is not declared diverged), so drift FAILS.
praxis="$D/.machine_readable/descriptiles/provisioning_praxis.deed"
cp "$praxis" "$work/praxis.bak"
sed -i -E 's|^([[:space:]]+:archetype[[:space:]]+)"docs"|\1""    |' "$praxis"
if drift; then bad "control: drift passed with the :archetype \"docs\" declaration edited out"
else yes "control: drift FAILS naming provisioning_praxis.deed once the \"docs\" declaration is edited out" grep -Fq 'provisioning_praxis.deed' "$work/drift2.log"; fi
cp "$work/praxis.bak" "$praxis"
yes "control: restored, drift passes again" drift
# Control 2: the removal list. Replay drift cannot see it (the replay prunes too, and the minted chora
# deed is declared diverged), so it is NOT where an edited-out declaration is caught: the FFI-test gate is.
# Declared and absent -> pruned (the FFI test is N/A, visibly); undeclared and absent -> NOT pruned, so the
# FFI test runs, finds no scaffold, and FAILS (never a silent skip).
pruned() { (cd "$D" && bash scripts/interface-pruned.sh "$D"); }
yes "declared removal + absent scaffold: pruned (FFI test N/A, visibly)" pruned
cp "$deed" "$work/deed.bak"
sed -i 's| "src/interface/"||' "$deed"
no "control: removal edited out of the deed -> not pruned (the FFI gate fails closed)" pruned
ffi_test() { (cd "$D" && bash tests/ffi_strings_test.sh) >/dev/null 2>&1; }
no "control: tests/ffi_strings_test.sh FAILS when the scaffold is absent and undeclared" ffi_test
cp "$work/deed.bak" "$deed"
# Control 3: the drift instrument itself bites on an undeclared hand-removal.
cp "$D/docs/status/PROOF-STATUS.adoc" "$work/ps.bak"; rm -f "$D/docs/status/PROOF-STATUS.adoc"
if drift; then bad "control: drift passed with a minted file deleted by hand"
else yes "control: drift FAILS naming a file deleted by hand and not declared" grep -Fq 'PROOF-STATUS.adoc' "$work/drift2.log"; fi
cp "$work/ps.bak" "$D/docs/status/PROOF-STATUS.adoc"

echo "── 4. root shape ──"
shape() { (cd "$D" && bash scripts/check-root-shape.sh) > "$work/shape.log" 2>&1; }
if shape; then ok "check-root-shape passes"; else bad "check-root-shape failed"; tail -5 "$work/shape.log" >&2; fi

echo "── 5. declaration and workspaces ──"
pd="$D/.machine_readable/descriptiles/provisioning_praxis.deed"
yes "provisioning deed declares :archetype \"docs\"" grep -Eq '^[[:space:]]+:archetype[[:space:]]+"docs"' "$pd"
# The engine reads declarations through canon's pinned deed parser, as scripts/quality-policy.sh obtains it.
DEED_LINT="$(cd "$D" && bash scripts/deed-lint-pin.sh 2>&1 | tail -n 1)"; export DEED_LINT
yes "pinned deed parser available" test -f "$DEED_LINT"
ws="$(cd "$D" && bash build/just/provision-lib.sh workspaces 2>&1)"
both_ws() { printf '%s\n' "$ws" | grep -Fxq $'scripts\ttool' && printf '%s\n' "$ws" | grep -Fxq $'.machine_readable/coaptation/core\ttool'; }
yes "the engine reads both workspaces (scripts, .machine_readable/coaptation/core)" both_ws
plain_ws() { (cd "$P" && bash build/just/provision-lib.sh workspaces 2>&1 | grep -q .); }
no "control: plain mint declares no workspace" plain_ws

# run_ws PATH VERB — the same call scripts/quality-policy.sh makes for a workspace verb.
run_ws() { (cd "$D" && PROVISION_ROOT="$D/$1" bash build/just/provision-lib.sh lang-run "$2") > "$work/ws.log" 2>&1; }
ws_ran() { run_ws "$1" "$2" && grep -Fq "PROVISION-RESULT verb=$2 outcome=override" "$work/ws.log" && grep -Fq "$3" "$work/ws.log"; }
for verb in fmt-check lint test; do
    if ws_ran scripts "$verb" "rust-helpers-check $verb: ok"; then ok "scripts workspace: $verb really ran (outcome=override, log asserted)"
    else bad "scripts workspace: $verb did not run and pass"; tail -8 "$work/ws.log" >&2; fi
done
yes "scripts workspace: the behaviour checks and their controls ran" grep -Fq 'merge-actions-lock refuses a conflicting entry' "$work/ws.log"
# Control: break a helper; the workspace must fail, so the check cannot pass vacuously.
cp "$D/scripts/edict-run.rs" "$work/edict-run.bak"
printf '\nfn broken( {\n' >> "$D/scripts/edict-run.rs"
no "control: scripts workspace test FAILS with a broken helper" run_ws scripts test
cp "$work/edict-run.bak" "$D/scripts/edict-run.rs"
printf 'fn  main( ){ let x=1 ;}\n' > "$D/scripts/unformatted.rs"
no "control: scripts workspace fmt-check FAILS on an unformatted helper" run_ws scripts fmt-check
rm -f "$D/scripts/unformatted.rs"

cw=.machine_readable/coaptation/core
yes "coaptation workspace: fmt-check ran" ws_ran "$cw" fmt-check 'PROVISION-RESULT verb=fmt-check outcome=override'
yes "coaptation workspace: lint (escape-hatch scan) ran" ws_ran "$cw" lint 'no proof escape hatches'
# Fail closed without the prover: PATH without idris2 must be a FAIL, never a pass or a skip.
nobin="$work/nobin"; mkdir -p "$nobin"
for t in bash env dirname cat grep sed awk sort mktemp rm find head tr cut wc sh bun uname git; do
    if p="$(command -v "$t" 2>/dev/null)"; then ln -sf "$p" "$nobin/$t"; fi
done
no_idris() { (cd "$D" && PATH="$nobin" PROVISION_ROOT="$D/$cw" bash build/just/provision-lib.sh lang-run test) > "$work/ws.log" 2>&1; }
if no_idris; then bad "control: coaptation test passed with no idris2 on PATH"
else yes "control: coaptation test FAILS closed without idris2" grep -Fq "'idris2' not found on PATH" "$work/ws.log"; fi
if command -v idris2 >/dev/null 2>&1; then
    if ws_ran "$cw" test 'Coaptation.idr' && grep -Fq 'PASS' "$work/ws.log"; then ok "coaptation workspace: idris2 --check passes (Coaptation.idr)"
    else bad "coaptation workspace test failed"; tail -8 "$work/ws.log" >&2; fi
else
    echo "  NOT RUN: idris2 is not installed; the Coaptation proof was NOT checked here (this is not a pass)"
fi

echo "── 7. shell is tooling, not product: the mint declares it ──"
# repo-init writes the default (tooling …) clause (scripts/tooling-default.sh --into) after the prune, so
# the clause names only what is on disk. `quality` then runs bash -n + shellcheck on every declared file
# (tests/quality-gate-test.sh exercises that gate on the template's own shell with shellcheck logged; this
# leg proves the MINT writes the right clause and that the files it declares pass the same checkers).
tooling_ok() { # DIR — the deed declares exactly the clause the generator derives from the tree as it is now
    local dir="$1" praxis="$1/.machine_readable/descriptiles/provisioning_praxis.deed" gen last
    gen="$(cd "$dir" && bash scripts/tooling-default.sh .)"
    [ -n "$gen" ] || return 1
    [ "$(grep -Ec '^[[:space:]]*\(tooling([[:space:]]|$)' "$praxis")" -eq 1 ] || return 1
    last="$(printf '%s\n' "$gen" | tail -n1)"
    printf '%s\n' "$gen" | sed '$d' | while IFS= read -r l; do grep -Fxq -- "$l" "$praxis" || exit 1; done || return 1
    grep -Fxq -- "${last})" "$praxis"
}
no_uncovered() { [ -z "$(cd "$1" && bash scripts/tooling-default.sh --uncovered .)" ]; }
shellcheck_all() { # DIR — bash -n and shellcheck (the tooling gate's checkers) on every shell file ON DISK in the mint (a mint's git index still lists the files it pruned, so git ls-files would name files that are gone)
    local dir="$1" f n=0
    command -v shellcheck >/dev/null 2>&1 || { echo "FAIL: shellcheck is required" >&2; return 1; }
    while IFS= read -r f; do
        n=$((n + 1))
        bash -n "$dir/$f" || { echo "bash -n: $f" >&2; return 1; }
        (cd "$dir" && shellcheck "$f") >/dev/null 2>&1 || { echo "shellcheck: $f" >&2; (cd "$dir" && shellcheck "$f" >&2); return 1; }
    done < <(cd "$dir" && find . \( -name .git -o -name node_modules -o -name target \) -prune -o -type f -name '*.sh' -print | sed 's#^\./##' | sort)
    [ "$n" -gt 0 ]
}
yes "docs mint: the deed declares exactly the clause the generator derives from the pruned tree (nothing stale, nothing missing)" tooling_ok "$D"
yes "docs mint: no shell/js is left outside the declared tooling paths" no_uncovered "$D"
yes "docs mint: every shell file it carries passes bash -n and shellcheck" shellcheck_all "$D"
yes "plain mint: the deed declares exactly the generated clause" tooling_ok "$P"
yes "plain mint: no shell/js is left outside the declared tooling paths" no_uncovered "$P"
yes "plain mint: every shell file it carries passes bash -n and shellcheck" shellcheck_all "$P"
yes "the mint carries .shellcheckrc (shellcheck follows source= only through it)" test -f "$D/.shellcheckrc"
# control: a declared path whose files are gone is stale, and the comparison sees it
cp -r "$D" "$work/stale-tooling" 2>/dev/null
rm -f "$work"/stale-tooling/scripts/rust-helpers-check.sh
rm -rf "$work"/stale-tooling/session "$work"/stale-tooling/benches
no "control: with the shell files of a declared path removed, the declaration no longer matches the tree" tooling_ok "$work/stale-tooling"

echo "── 8. TEST-NEEDS is an empty, child-owned stub at mint (owner ruling 2026-12-08) ──"
# The template keeps a test inventory of ITS OWN modules and a CRG grade in docs/status/TEST-NEEDS.adoc.
# A child inherits neither: repo-init installs build/templates/TEST-NEEDS.adoc.in instead, as it does for
# ROADMAP.adoc, and declares the file in (variant (paths :diverged)). Checked on all four mints: plain and
# docs (minted above) and rust-cli and julia-library (minted here).
echo "── mint: rust-cli, julia-library ──"
if mint rust rust-cli; then ok "just repo-init rust-cli completes"; else bad "rust-cli mint failed"; tail -15 "$work/rust.mint.log" >&2; exit 1; fi
if mint julia julia-library; then ok "just repo-init julia-library completes"; else bad "julia-library mint failed"; tail -15 "$work/julia.mint.log" >&2; exit 1; fi
tn=docs/status/TEST-NEEDS.adoc
claim_re='CRG|ACHIEVED|\[x\]|✅|PASSING|^\|[^=]|Source modules|rsr-template-repo'
yes "control: the claim detector fires on the TEMPLATE's own inventory (it claims a CRG grade and a module list)" grep -Eq "$claim_re" "$repo/$tn"
yes "the template's TEST-NEEDS is unchanged by the mint work (the snapshot equals this checkout)" cmp -s "$repo/$tn" "$T/$tn"
stub_ok() { # DIR — an empty, child-owned stub: titled with the child's name, no claim line, not the template's text
    local dir="$1"
    [ -f "$dir/$tn" ] || return 1
    grep -qxF '= MintCheck TEST-NEEDS' "$dir/$tn" || return 1
    ! grep -Eq "$claim_re" "$dir/$tn" || return 1
    ! cmp -s "$dir/$tn" "$repo/$tn" || return 1
    ! grep -qE '\{\{[A-Za-z_]+\}\}' "$dir/$tn"
}
declared_diverged() { (cd "$1" && bash scripts/deed-field.sh --list "$1/mintcheck_chora.deed" variant/paths diverged 2>/dev/null) | grep -Fxq "$tn"; }
drift_in() { (cd "$1" && RSR_MINT_TOOL_CACHE="$work/tools" bash scripts/check-mint-drift.sh "$T") > "$work/drift-$(basename "$1").log" 2>&1; }
validate_in() { (cd "$1" && just validate) > "$work/validate-$(basename "$1").log" 2>&1; }
for m in plain docs rust julia; do
    dir="$work/$m"
    yes "$m mint: TEST-NEEDS is the empty stub (child's title, no claim line, none of the template's text)" stub_ok "$dir"
    yes "$m mint: TEST-NEEDS is declared in (variant (paths :diverged))" declared_diverged "$dir"
    if drift_in "$dir"; then ok "$m mint: check-mint-drift passes"; else bad "$m mint: check-mint-drift failed"; tail -8 "$work/drift-$m.log" >&2; fi
    if validate_in "$dir"; then ok "$m mint: just validate passes"; else bad "$m mint: just validate failed"; tail -8 "$work/validate-$m.log" >&2; fi
done
# controls: the declaration is what makes the file the child's to edit. A child that writes its own
# needs into TEST-NEEDS passes drift while the file is declared diverged, and fails it (naming the file)
# once the declaration is gone.
cp "$D/$tn" "$work/tn8.bak"; dd8="$D/mintcheck_chora.deed"; cp "$dd8" "$work/chora8.bak"
printf '\n* the child'"'"'s own need: a test for the importer\n' >> "$D/$tn"
yes "a child's own edit of TEST-NEEDS passes drift while the file is declared diverged" drift_in "$D"
sed -i 's#"docs/status/TEST-NEEDS.adoc" ##; s# "docs/status/TEST-NEEDS.adoc"##' "$dd8"
if drift_in "$D"; then bad "control: drift passed with the child's TEST-NEEDS edit and no declaration"
else yes "control: drift FAILS naming TEST-NEEDS once its declaration is removed" grep -Fq 'TEST-NEEDS' "$work/drift-docs.log"; fi
cp "$work/chora8.bak" "$dd8"; cp "$work/tn8.bak" "$D/$tn"
yes "control: restored, drift passes again" drift_in "$D"

echo "── 9. the eclexiaiser check fails closed, and a mint that pruned the manifest declares it (owner ruling 2026-12-08) ──"
# scripts/check-eclexiaiser-manifest.sh validates .machine_readable/configs/eclexiaiser.toml. A mint that pruned
# the Zig FFI seam also prunes the manifest (scripts/prune-eclexiaiser-sources.sh) and declares it in
# (variant (paths :removed)); the check then reports an explicit SKIP. A mint that kept the manifest passes on it.
ecl_status() { (cd "$1" && bash scripts/check-eclexiaiser-manifest.sh --status .); }
ecl_rc() { (cd "$1" && bash scripts/check-eclexiaiser-manifest.sh . >"$work/ecl.out" 2>&1); }
for m in plain docs rust julia; do
    dir="$work/$m"
    if [ -f "$dir/.machine_readable/configs/eclexiaiser.toml" ]; then want=valid; else want=declared-removed; fi
    got="$(ecl_status "$dir")"
    if [ "$got" = "$want" ]; then ok "$m mint: eclexiaiser status is $got (manifest $([ "$want" = valid ] && echo present || echo pruned and declared removed))"
    else bad "$m mint: eclexiaiser status is '$got', wanted $want"; fi
    if ecl_rc "$dir"; then ok "$m mint: the eclexiaiser check exits 0"; else bad "$m mint: the eclexiaiser check failed"; cat "$work/ecl.out" >&2; fi
done
yes "control: the plain mint (seam kept) keeps the manifest and passes on the real file" test "$(ecl_status "$work/plain")" = valid
yes "docs mint: the explicit SKIP names the declaration and says it is not a pass" bash -c "cd '$D' && bash scripts/check-eclexiaiser-manifest.sh . 2>&1 | grep -Eq '^SKIP: .*declares it removed.*NOT a pass'"
# control: take away the declaration (and the file stays gone): the same repo now FAILS, never a vacuous pass
cp "$D/mintcheck_chora.deed" "$work/chora9.bak"
sed -i 's#"\.machine_readable/configs/eclexiaiser\.toml" ##; s# "\.machine_readable/configs/eclexiaiser\.toml"##' "$D/mintcheck_chora.deed"
if ecl_rc "$D"; then bad "control: the check passed with the manifest absent and undeclared"
else yes "control: absent and undeclared FAILS (status absent)" test "$(ecl_status "$D")" = absent; fi
cp "$work/chora9.bak" "$D/mintcheck_chora.deed"
yes "control: restored, the declared SKIP returns" test "$(ecl_status "$D")" = declared-removed

echo
echo "docs_mint_test: $pass checks passed, $failed failed"
[ "$failed" -eq 0 ]
