#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# quality-gate-test.sh — self-test for the `quality` recipe's typed N/A exemption.
#
# Rule under test (owner ruling 2026-12-07): a verb's "N/A for" output is accepted by
# `just quality` ONLY IF the deed DECLARES `:archetype "docs"` AND language detection
# reports exactly `docs`. An inference is not a declaration; N/A is otherwise not a pass.
#
# Each case builds a throwaway repo around the REAL `quality` recipe (extracted from
# the root Justfile, never re-typed) and the REAL provisioning engine, with stubbed
# hygiene/test verbs. Fail-closed: any case that does not behave as stated fails the
# script, an empty extraction fails the script, and a control case proves the harness
# can observe a failure at all. It prints no raw fixture output on success, so the
# fixtures' "N/A for" lines cannot leak into the outer `just quality`.
#
# Usage: bash tests/quality-gate-test.sh        Exit: 0 all cases hold | 1 a case failed
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
command -v just >/dev/null 2>&1 || { echo "FAIL: just is not installed; the quality gate cannot be exercised." >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'case "$WORK" in /*) [ -d "$WORK" ] && rm -rf -- "$WORK" ;; esac' EXIT

FAILS=0
CASES=0
ok()  { CASES=$((CASES+1)); printf '  PASS  %s\n' "$1"; }
bad() { CASES=$((CASES+1)); FAILS=$((FAILS+1)); printf '  FAIL  %s\n' "$1" >&2; }

# The real recipe, verbatim: from `quality:` up to the next top-level comment block.
RECIPE="$WORK/quality.recipe"
awk '/^quality:/{p=1} /^# File hygiene:/{p=0} p' "$REPO/Justfile" > "$RECIPE"
if [ "$(wc -l < "$RECIPE")" -lt 2 ] || ! grep -q 'quality-policy.sh' "$RECIPE"; then
    echo "FAIL: could not extract the real quality recipe from Justfile (or it does not call scripts/quality-policy.sh)." >&2
    exit 1
fi

# new_fixture NAME ARCHETYPE [EXTRA_DEED_LINES] [HYGIENE_BODY] [TEST_BODY]
new_fixture() {
    local d="$WORK/$1" arch="$2" extra="${3:-}" hyg="${4:-@echo hygiene-ok}" tst="${5:-@echo test-ok}"
    mkdir -p "$d/build/just" "$d/.machine_readable/descriptiles"
    mkdir -p "$d/scripts"
    cp "$REPO/scripts/quality-policy.sh" "$d/scripts/"
    cp "$REPO/build/just/provision-lib.sh" "$REPO/build/just/provision.just" "$d/build/just/"
    {
        echo "(praxis-deed"
        echo "  :repo \"hyperpolymath/fixture\""
        echo "  :archetype \"$arch\""
        [ -n "$extra" ] && printf '%s\n' "$extra"
        echo "  :opsm-note \"\")"
    } > "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
    {
        echo "mod provision 'build/just/provision.just'"
        echo "fmt-check: provision::fmt-check"
        echo "lint: provision::lint"
        printf 'hygiene:\n    %s\n' "$hyg"
        printf 'test:\n    %s\n' "$tst"
        cat "$RECIPE"
    } > "$d/Justfile"
    printf '%s' "$d"
}

# run_quality DIR — runs the real recipe in DIR; sets OUT (stdout+stderr) and ST.
# lychee, if installed on the host, is shadowed by a no-op so `lint` behaves the same
# everywhere (the docs lint command is host-dependent; it is not what is under test).
run_quality() {
    local d="$1"
    mkdir -p "$d/.shim"
    printf '#!/bin/sh\nexit 0\n' > "$d/.shim/lychee"; chmod +x "$d/.shim/lychee"
    # shellcheck disable=SC2016  # the shim's own $* and ${CARGO_RC} must stay literal
    # cargo records each invocation and exits ${CARGO_RC:-0}: proves workspace verbs really run.
    printf '#!/bin/sh\necho "$*" >> "%s/.cargo.log"\nexit "${CARGO_RC:-0}"\n' "$d" > "$d/.shim/cargo"; chmod +x "$d/.shim/cargo"
    OUT="$(cd "$d" && PATH="$d/.shim:$PATH" just quality 2>&1)"; ST=$?
}

has() { printf '%s\n' "$OUT" | grep -qE -- "$1"; }

# --- harness control (f) ----------------------------------------------------
# A recipe that must fail (test verb exits 1, nothing exempt) has to be OBSERVED as
# failing, and an expect-pass check run against it has to be reported as a failure.
# If this cannot tell the two apart, every other PASS below is meaningless.
d=$(new_fixture control library "" "@echo hygiene-ok" "@exit 1")
run_quality "$d"
if [ "$ST" -ne 0 ] && has "FAIL: 'test' exited"; then ok "(f) control: a failing quality run is observed as failing (exit $ST)"
else bad "(f) control: harness did not observe a deliberately failing run (exit $ST)"; fi
# ...and the opposite polarity: a fully wired library (no N/A, nothing exempt) is
# observed as passing, so exit status is not stuck at either value.
d=$(new_fixture control-pass library '  :fmt-check "true"
  :lint "true"')
run_quality "$d"
if [ "$ST" -eq 0 ] && has 'All quality checks ran and passed' && ! has 'EXEMPT'; then ok "(f) control: a fully wired run is observed as passing (exit $ST)"
else bad "(f) control: harness did not observe a deliberately passing run (exit $ST)"; fi

# --- (a) declared docs + only docs -> passes, with EXEMPT lines ---------------
d=$(new_fixture a-declared-docs docs)
run_quality "$d"
if [ "$ST" -eq 0 ] && has "EXEMPT: 'fmt-check' N/A, repository declared documentation-only \(:archetype \"docs\"\) and no code language detected" \
   && has 'hygiene-ok' && has 'test-ok' && ! has 'FAIL' && ! has 'All quality checks ran and passed'; then
    ok "(a) declared docs + docs only -> passes, loud EXEMPT line, summary does not claim the verbs ran"
else bad "(a) declared docs + docs only (exit $ST)"; printf '%s\n' "$OUT" | sed 's/N\/A for/N-A for/' >&2; fi

# --- (b) empty archetype (inferred docs) + only docs -> FAILS ----------------
d=$(new_fixture b-inferred-docs "")
run_quality "$d"
if [ "$ST" -ne 0 ] && has "FAIL: 'fmt-check' ran nothing" && ! has 'EXEMPT'; then
    ok "(b) empty archetype, inferred docs -> FAILS, no exemption (an inference is not a declaration)"
else bad "(b) inferred docs must not be exempt (exit $ST)"; fi

# --- (c) declared docs + a Cargo.toml -> FAILS, naming rust ------------------
d=$(new_fixture c-docs-with-rust docs)
printf '[package]\nname = "x"\nversion = "0.0.0"\n' > "$d/Cargo.toml"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: contradiction: .*declares :archetype "docs" but code languages were detected: rust' && ! has 'EXEMPT'; then
    ok "(c) declared docs + Cargo.toml -> FAILS naming rust"
else bad "(c) declared docs with code present must fail naming the language (exit $ST)"; fi

# --- (c2) the same with two languages: both are named -----------------------
d=$(new_fixture c2-docs-with-two docs)
printf '{}\n' > "$d/package.json"; printf 'const std = @import("std");\n' > "$d/build.zig"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'detected: zig bun' && ! has 'EXEMPT'; then ok "(c2) declared docs + build.zig + package.json -> FAILS naming zig and bun"
else bad "(c2) multiple detected languages must all be named (exit $ST)"; fi

# --- (d) declared library + N/A -> FAILS as today ---------------------------
d=$(new_fixture d-library library)
run_quality "$d"
if [ "$ST" -ne 0 ] && has "FAIL: 'fmt-check' ran nothing" && ! has 'EXEMPT'; then ok "(d) declared library + N/A -> FAILS as before"
else bad "(d) declared library must not be exempt (exit $ST)"; fi

# --- (e) a verb that exits non-zero under declared docs -> FAILS -------------
d=$(new_fixture e-verb-fails docs '  :fmt-check "exit 7"')
run_quality "$d"
if [ "$ST" -ne 0 ] && has "FAIL: 'fmt-check' exited" ; then ok "(e) declared docs, fmt-check exits non-zero -> FAILS (exemption never masks a failure)"
else bad "(e) a failing verb must fail even when exempt (exit $ST)"; fi

# --- (g) hygiene / test are never exempted from running or passing -----------
d=$(new_fixture g-hygiene-fails docs "" "@exit 1")
run_quality "$d"
if [ "$ST" -ne 0 ] && has "FAIL: 'hygiene' exited"; then ok "(g) declared docs, hygiene fails -> FAILS"
else bad "(g) hygiene failure must fail under declared docs (exit $ST)"; fi
d=$(new_fixture g2-test-na docs "" "@echo hygiene-ok" "@echo 'info  test: N/A for docs (archetype: docs) — nothing to run'")
run_quality "$d"
if [ "$ST" -eq 0 ] && has "EXEMPT: 'test' N/A"; then ok "(g2) declared docs, test reports N/A -> EXEMPT (declared, evidenced)"
else bad "(g2) test N/A under a valid declaration should be an EXEMPT line (exit $ST)"; fi

# --- (g3-g5) code below detect_langs' depth limits -> FAILS (parent addendum, trope-studio) ---
d=$(new_fixture i-deep-rust docs)
mkdir -p "$d/experiments/text-roundtrip-wasm/wasm-shim"
printf '[package]\nname = "x"\nversion = "0.0.0"\n' > "$d/experiments/text-roundtrip-wasm/wasm-shim/Cargo.toml"
if [ "$(cd "$d" && PROVISION_ROOT="$d" bash build/just/provision-lib.sh langs | tr '\n' ' ')" = "docs " ]; then ok "(g3) precondition: detect_langs alone reports only docs for a depth-4 Cargo.toml"
else bad "(g3) precondition: expected detect_langs to miss the depth-4 Cargo.toml"; fi
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*Cargo.toml' && ! has 'EXEMPT'; then ok "(g3) declared docs + Cargo.toml at depth 4 -> FAILS naming the file"
else bad "(g3) deep code must defeat the exemption (exit $ST)"; fi
d=$(new_fixture i2-deep-js docs)
mkdir -p "$d/a/b/c/d/e"; printf 'x\n' > "$d/a/b/c/d/e/app.mjs"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'app\.mjs' && ! has 'EXEMPT'; then ok "(g4) declared docs + deep .mjs source -> FAILS"
else bad "(g4) deep source file must defeat the exemption (exit $ST)"; fi
d=$(new_fixture i3-vendored docs)
mkdir -p "$d/node_modules/p" "$d/target"; printf 'x\n' > "$d/node_modules/p/i.js"; printf 'x\n' > "$d/target/a.rs"
run_quality "$d"
if [ "$ST" -eq 0 ] && has 'EXEMPT'; then ok "(g5) node_modules/ and target/ are excluded from the scan"
else bad "(g5) vendored dirs must not defeat the exemption (exit $ST)"; fi

# --- sub-workspaces (parent addendum 2): (h)-(l) --------------------------------
WS='  (workspaces (workspace :path "experiments/w" :archetype "library"))'
mkws() { mkdir -p "$1/experiments/w"; printf '[package]\nname = "w"\nversion = "0.0.0"\n' > "$1/experiments/w/Cargo.toml"; }

# (h) root docs + a declared Rust workspace -> the workspace's verbs actually run; passes
d=$(new_fixture h-ws-rust docs "$WS"); mkws "$d"
run_quality "$d"
if [ "$ST" -eq 0 ] && has 'workspace experiments/w' && has "EXEMPT: 'fmt-check' N/A, repository declared" \
   && grep -q 'fmt' "$d/.cargo.log" 2>/dev/null && grep -q 'clippy' "$d/.cargo.log" && grep -q '^test' "$d/.cargo.log"; then
    ok "(h) root docs + declared Rust workspace -> workspace fmt-check/lint/test really ran (cargo log), root still EXEMPT, passes"
else bad "(h) root docs + declared Rust workspace (exit $ST)"; fi

# (i) Rust outside any declared workspace -> FAILS
d=$(new_fixture i-outside docs "$WS"); mkws "$d"; mkdir -p "$d/other/a/b/c/d"; printf '[package]\nname = "o"\n' > "$d/other/a/b/c/d/Cargo.toml"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*other/a/b/c/d/Cargo.toml'; then ok "(i) Rust outside any declared workspace (deep) -> FAILS naming the file"
else bad "(i) code outside a workspace must fail (exit $ST)"; fi

# (j) declared workspace path missing -> FAILS
d=$(new_fixture j-missing docs "$WS")
run_quality "$d"
if [ "$ST" -ne 0 ] && has "workspace 'experiments/w': declared path does not exist"; then ok "(j) declared workspace path missing -> FAILS"
else bad "(j) a missing workspace path must fail (exit $ST)"; fi

# (k) a workspace verb that fails -> root FAILS
d=$(new_fixture k-ws-verb-fails docs "$WS"); mkws "$d"
export CARGO_RC=1; run_quality "$d"; unset CARGO_RC
if [ "$ST" -ne 0 ] && has "FAIL: 'fmt-check' exited 1 \(workspace experiments/w\)"; then ok "(k) a failing workspace verb -> root quality FAILS"
else bad "(k) a failing workspace verb must fail the root (exit $ST)"; fi

# (l) declared workspace holding no code -> FAILS (stale); (l2) docs workspace holding code -> FAILS; (l3) docs workspace, no code -> EXEMPT
d=$(new_fixture l-stale docs "$WS"); mkdir -p "$d/experiments/w"; printf 'notes\n' > "$d/experiments/w/README.adoc"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'holds no code \(stale declaration'; then ok "(l) declared non-docs workspace with no code -> FAILS (stale)"
else bad "(l) a stale workspace declaration must fail (exit $ST)"; fi
d=$(new_fixture l2-docs-ws-code docs '  (workspaces (workspace :path "experiments/w" :archetype "docs"))'); mkws "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'declared :archetype "docs" but holds code'; then ok "(l2) docs workspace that holds code -> FAILS"
else bad "(l2) a docs workspace with code must fail (exit $ST)"; fi
d=$(new_fixture l3-docs-ws-ok docs '  (workspaces (workspace :path "experiments/w" :archetype "docs"))'); mkdir -p "$d/experiments/w"; printf 'notes\n' > "$d/experiments/w/README.adoc"
run_quality "$d"
if [ "$ST" -eq 0 ] && has "EXEMPT: 'fmt-check' N/A, workspace experiments/w declared documentation-only"; then ok "(l3) docs workspace with no code -> workspace verbs EXEMPT"
else bad "(l3) a valid docs workspace should be exempt (exit $ST)"; fi
d=$(new_fixture l4-malformed docs '  (workspaces (workspace :path "experiments/w"))')
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'malformed workspace declaration'; then ok "(l4) malformed workspace declaration -> FAILS (never ignored)"
else bad "(l4) a malformed declaration must fail (exit $ST)"; fi

# --- (p) engine interfaces the policy reads -----------------------------------------
eng() { (cd "$1" && PROVISION_ROOT="$1" bash build/just/provision-lib.sh "${@:2}" 2>/dev/null); }
if [ "$(eng "$WORK/a-declared-docs" deed-get archetype)" = docs ]; then ok "(p) deed-get returns the raw declared archetype"; else bad "(p) deed-get archetype"; fi
if [ -z "$(eng "$WORK/b-inferred-docs" deed-get archetype)" ] && [ "$(eng "$WORK/b-inferred-docs" langs)" = docs ]; then ok "(p) deed-get is empty for an inferred docs (detection alone says docs)"; else bad "(p) inferred docs must read as undeclared"; fi
if [ "$(eng "$WORK/h-ws-rust" workspaces)" = "$(printf 'experiments/w\tlibrary')" ]; then ok "(p) workspaces reader returns path<TAB>archetype"; else bad "(p) workspaces reader"; fi
if [ "$(eng "$WORK/h-ws-rust" deed-get archetype)" = docs ]; then ok "(p) a workspace's :archetype does not leak into the root's"; else bad "(p) workspace archetype leaked into the root read"; fi
if eng "$WORK/h-ws-rust" version | grep -qx 'result-protocol: 1'; then ok "(p) engine announces result-protocol: 1"; else bad "(p) result-protocol line"; fi
wsres="$( { cd "$WORK/h-ws-rust" && PROVISION_ROOT="$WORK/h-ws-rust/experiments/w" bash build/just/provision-lib.sh lang-run lint 2>&1 >/dev/null; } || true)"
if printf '%s\n' "$wsres" | grep -qx 'PROVISION-RESULT verb=lint outcome=ran langs=rust archetype=library'; then
    ok "(p) PROVISION_ROOT runs a verb inside a workspace and emits a typed result line"
else bad "(p) PROVISION_ROOT / PROVISION-RESULT line"; fi

# --- (m) comments declare nothing (regression: a commented :archetype "docs" was read) ---
# The comment sits ABOVE the real field, where a first-match reader would take it.
d=$(new_fixture m-commented "")
sed -i '1i ;; the docs shape would be :archetype "docs" but this repo is not it' "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
if [ -z "$(eng "$d" deed-get archetype)" ]; then ok "(m) deed-get ignores a commented-out :archetype \"docs\" above the real field"; else bad "(m) a comment was read as a declaration"; fi
run_quality "$d"
if [ "$ST" -ne 0 ] && has "FAIL: 'fmt-check' ran nothing" && ! has 'EXEMPT'; then ok "(m) a commented-out :archetype \"docs\" does not exempt"
else bad "(m) a comment must not declare docs (exit $ST)"; fi

# --- (n) typed outcomes: policy reads the PROVISION-RESULT line, not prose -----------
d=$(new_fixture n-typed docs "" "@echo hygiene-ok" "@echo 'PROVISION-RESULT verb=test outcome=na langs=docs archetype=docs' >&2")
run_quality "$d"
if [ "$ST" -eq 0 ] && has "EXEMPT: 'test' N/A" && ! has 'TRANSITIONAL'; then ok "(n) typed outcome=na is classified without prose, under a declaration"
else bad "(n) typed N/A line must classify as N/A (exit $ST)"; fi
d=$(new_fixture n2-typed-library library "" "@echo hygiene-ok" "@echo 'PROVISION-RESULT verb=test outcome=na langs=docs archetype=library' >&2")
run_quality "$d"
if [ "$ST" -ne 0 ] && has "FAIL: 'test' ran nothing"; then ok "(n2) typed outcome=na without a declaration -> FAILS"
else bad "(n2) typed N/A without declaration must fail (exit $ST)"; fi

# --- (o) TRANSITIONAL fallback is announced, and still fails closed -------------------
# An engine that does not emit PROVISION-RESULT (canon before the patch): no protocol line.
tr_fixture() { # NAME ARCHETYPE
    local t; t=$(new_fixture "$1" "$2")
    sed -i 's/; echo "result-protocol: 1"//; s/^  printf .PROVISION-RESULT.*$/  :/' "$t/build/just/provision-lib.sh"
    printf '%s' "$t"
}
d=$(tr_fixture o-old-engine docs)
if (cd "$d" && bash build/just/provision-lib.sh version | grep -q result-protocol) ; then bad "(o) precondition: the old-engine fixture still announces result-protocol"; else ok "(o) precondition: old-engine fixture announces no result-protocol"; fi
run_quality "$d"
if [ "$ST" -eq 0 ] && has "TRANSITIONAL: classifying by 'N/A for' text until provision-lib emits PROVISION-RESULT" && has "EXEMPT: 'fmt-check'"; then
    ok "(o) old engine: fallback is announced loudly, and a declared docs repo still passes"
else bad "(o) old-engine fallback must be announced (exit $ST)"; printf '%s\n' "$OUT" | sed 's/N\/A for/N-A for/' | head -8 >&2; fi
d=$(tr_fixture o2-old-engine-library library)
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'TRANSITIONAL' && has "FAIL: 'fmt-check' ran nothing"; then ok "(o2) old engine, undeclared: announced AND fails closed on prose N/A"
else bad "(o2) old engine fallback must still fail an undeclared N/A (exit $ST)"; fi
d=$(new_fixture o3-current docs)
run_quality "$d"
if has 'TRANSITIONAL'; then bad "(o3) a current engine must not print TRANSITIONAL"; else ok "(o3) a current engine does not print TRANSITIONAL"; fi

# --- (q) an engine without the new readers fails closed -------------------------------
d=$(new_fixture q-no-readers docs)
sed -i 's/^  deed-get)  .*$//' "$d/build/just/provision-lib.sh"
run_quality "$d"
if [ "$ST" -ne 0 ] && has "lacks 'deed-get'"; then ok "(q) an engine without deed-get -> FAILS closed"
else bad "(q) a too-old engine must fail closed (exit $ST)"; fi

echo ""
if [ "$FAILS" -ne 0 ]; then echo "quality-gate-test: ${FAILS} of ${CASES} checks FAILED" >&2; exit 1; fi
echo "quality-gate-test: ${CASES} checks passed"
