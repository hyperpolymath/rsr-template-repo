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

# The pinned deed parser the policy reads declarations through. Obtaining it is part of the
# test: without it nothing below means anything, so this fails loudly rather than skipping.
if ! LINT="$(bash "$REPO/scripts/deed-lint-pin.sh" 2>&1 | tail -n 1)" || [[ ! -f "$LINT" ]]; then
    echo "FAIL: cannot obtain the pinned deed_lint.js (needs bun, and network or STANDARDS_DIR/DEED_LINT): ${LINT}" >&2
    exit 1
fi
command -v bun >/dev/null 2>&1 || { echo "FAIL: bun is required (canon's deed parser)." >&2; exit 1; }
REAL_SHELLCHECK="$(command -v shellcheck 2>/dev/null || true)"
[[ -n "$REAL_SHELLCHECK" ]] || { echo "FAIL: shellcheck is required (the tooling gate's checker, and this test asserts it runs)." >&2; exit 1; }
export DEED_LINT="$LINT"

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
    cp "$REPO/build/just/provision.just" "$d/build/just/"
    # The policy's own machinery is shell, and shell is code to the whole-tree scan. Fixtures link it
    # (find -type f does not follow links) so they stay docs-only; REAL=1 copies it, as a minted repo has it.
    if [[ "${REAL:-0}" == 1 ]]; then
        cp "$REPO/scripts/quality-policy.sh" "$REPO/scripts/deed-lint-pin.sh" "$d/scripts/"
        cp "$REPO/build/just/provision-lib.sh" "$d/build/just/"
    else
        ln -s "$REPO/scripts/quality-policy.sh" "$REPO/scripts/deed-lint-pin.sh" "$d/scripts/"
        ln -s "$REPO/build/just/provision-lib.sh" "$d/build/just/provision-lib.sh"
    fi
    {
        echo ";; SPDX-License-Identifier: MPL-2.0"
        echo ";; SPDX-FileCopyrightText: 2026 fixture"
        echo "(praxis-deed"
        echo "  :schema-version \"1.0.0\""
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
    # cargo records each invocation and exits ${CARGO_RC:-0}: proves workspace verbs really run.
    printf '%s\n' '#!/bin/sh' "echo \"\$*\" >> \"$d/.cargo.log\"" "exit \"\${CARGO_RC:-0}\"" > "$d/.shim/cargo"; chmod +x "$d/.shim/cargo"
    # The shim records every file it is asked to check, then runs the real checker: proves the gate ran it.
    printf '#!/bin/sh\necho "$*" >> "%s/.shlog"\nexec "%s" "$@"\n' "$d" "$REAL_SHELLCHECK" > "$d/.shim/shellcheck"; chmod +x "$d/.shim/shellcheck"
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
if [ "$ST" -ne 0 ] && has 'needs exactly :path and :archetype'; then ok "(l4) a workspace without :archetype -> FAILS naming the shape (never ignored)"
else bad "(l4) a malformed declaration must fail (exit $ST)"; fi

# --- (r)-(u) declarations are read through the pinned parser, and fail closed -----------
# (r) a deed that does not parse
d=$(new_fixture r-unparseable docs)
printf '(praxis-deed\n  :archetype "docs"\n' >> "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'does not parse' && ! has 'EXEMPT'; then ok "(r) a deed that does not parse -> quality FAILS naming the cause, no exemption"
else bad "(r) an unparseable deed must fail quality (exit $ST)"; fi
# (s) the parser is unavailable (no explicit path, no checkout, fetching forbidden)
d=$(new_fixture s-no-linter docs)
mkdir -p "$d/.shim"; printf '#!/bin/sh\nexit 0\n' > "$d/.shim/lychee"; chmod +x "$d/.shim/lychee"
OUT="$(cd "$d" && env -u DEED_LINT STANDARDS_DIR="$d/none" DEED_LINT_FETCH=0 PATH="$d/.shim:$PATH" just quality 2>&1)"; ST=$?
if [ "$ST" -ne 0 ] && has 'no pinned deed parser is available' && ! has 'EXEMPT'; then ok "(s) deed_lint unavailable -> quality FAILS, nothing exempted"
else bad "(s) a missing parser must fail quality (exit $ST)"; fi
# (s2) a linter that is not the pinned one is refused, even if it is a real linter
d=$(new_fixture s2-unpinned docs)
cp "$LINT" "$d/deed_lint.js"; printf '\n// tampered\n' >> "$d/deed_lint.js"
OUT="$(cd "$d" && env DEED_LINT="$d/deed_lint.js" STANDARDS_DIR="$d/none" DEED_LINT_FETCH=0 PATH="$d/.shim:$PATH" just quality 2>&1)"; ST=$?
if [ "$ST" -ne 0 ] && has 'refusing to run it' && ! has 'EXEMPT'; then ok "(s2) an unpinned deed_lint.js is refused -> quality FAILS"
else bad "(s2) an unpinned linter must be refused (exit $ST)"; fi
# (s3) bun is missing: PATH holds the tools the policy and engine need, and no bun
d=$(new_fixture s3-no-bun docs)
nb="$d/.nobun"; mkdir -p "$nb"
for t in bash env sh just git grep sed find sort tr cut head tail wc cat dirname basename sha256sum mktemp rm mkdir printf cp sleep date awk uname timeout; do
    p="$(command -v "$t" 2>/dev/null || true)"; [[ -n "$p" ]] && ln -sf "$p" "$nb/$t"
done
if PATH="$nb" bash -c 'command -v bun' >/dev/null 2>&1; then bad "(s3) precondition: bun is still reachable"; else ok "(s3) precondition: the restricted PATH has no bun"; fi
OUT="$(cd "$d" && env PATH="$nb" just quality 2>&1)"; ST=$?
if [ "$ST" -ne 0 ] && has 'bun is not installed' && ! has 'EXEMPT'; then ok "(s3) bun missing -> quality FAILS naming bun, nothing exempted"
else bad "(s3) a missing bun must fail quality (exit $ST)"; printf '%s\n' "$OUT" | sed 's/N\/A for/N-A for/' | head -6 >&2; fi
# (t) a deed whose :archetype is not a string
d=$(new_fixture t-bad-shape docs)
sed -i 's/:archetype "docs"/:archetype docs/' "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'is not a string' && ! has 'EXEMPT'; then ok "(t) an :archetype of the wrong shape -> quality FAILS naming it"
else bad "(t) a wrong-shaped declaration must fail (exit $ST)"; fi
# (u) odd spacing and a trailing comment are the grammar's business, not a grep's
d=$(new_fixture u-spacing docs)
sed -i 's/^  :archetype "docs"/  :archetype      "docs"   ; trailing comment :archetype "library"/' "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
run_quality "$d"
if [ "$ST" -eq 0 ] && has "EXEMPT: 'fmt-check'"; then ok "(u) odd spacing and a trailing comment still read as the declaration"
else bad "(u) the parser must read odd spacing (exit $ST)"; fi

# (v) a field split across lines: only a real parser reads it; a grep would see an undeclared repo
d=$(new_fixture v-multiline docs)
sed -i 's/^  :archetype "docs"/  :archetype\n    "docs"/' "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
run_quality "$d"
if [ "$ST" -eq 0 ] && has "EXEMPT: 'fmt-check'"; then ok "(v) a declaration split across lines is read by the parser"
else bad "(v) the parser must read a multi-line field (exit $ST)"; fi

# --- (x) the code set: *.sh, *.py, *.cjs (owner ruling 2026-12-07) --------------------------
for ext in sh py cjs; do
    d=$(new_fixture "x-$ext" docs)
    mkdir -p "$d/docs/deep/er"; printf 'x\n' > "$d/docs/deep/er/thing.$ext"
    run_quality "$d"
    if [ "$ST" -ne 0 ] && has "contradiction:.*thing\\.$ext" && ! has 'EXEMPT'; then ok "(x) declared docs + a deep *.$ext file -> FAILS naming it"
    else bad "(x) a *.$ext file must defeat the docs exemption (exit $ST)"; fi
done

# --- tooling: SHELL IS TOOLING, NOT PRODUCT (owner ruling 2026-12-07) ---------------------------------
TL='  (tooling (set :paths ("tools/*.sh") :check "shell"))'
mktool() { mkdir -p "$1/tools"; printf '#!/usr/bin/env bash\necho ok\n' > "$1/tools/a.sh"; printf '#!/usr/bin/env bash\necho fine\n' > "$1/tools/b.sh"; }
# (y1) a docs repo whose scripts are declared tooling passes; the gate really ran shellcheck on each file
d=$(new_fixture y1-tooling docs "$TL"); mktool "$d"
run_quality "$d"
if [ "$ST" -eq 0 ] && has "EXEMPT: 'fmt-check'" && has 'tooling: 2 file\(s\) checked, all passed' \
   && grep -qx 'tools/a.sh' "$d/.shlog" && grep -qx 'tools/b.sh' "$d/.shlog"; then ok "(y1) docs repo + declared shell tooling passes; shellcheck really ran on every matched file (log asserted)"
else bad "(y1) declared tooling should pass (exit $ST)"; printf '%s\n' "$OUT" | sed 's/N\/A for/N-A for/' | tail -6 >&2; fi
# (y2) a shellcheck failure in tooling fails the root
d=$(new_fixture y2-shellcheck-fails docs "$TL"); mktool "$d"; printf '%s\n' '#!/usr/bin/env bash' "echo \$unquoted" > "$d/tools/bad.sh"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: tooling tools/bad.sh: shellcheck' && ! has 'FAIL: tooling tools/a.sh'; then ok "(y2) a shellcheck failure in tooling -> quality FAILS naming the file"
else bad "(y2) a shellcheck failure must fail quality (exit $ST)"; fi
# (y3) a syntax error fails (bash -n)
d=$(new_fixture y3-syntax docs "$TL"); mktool "$d"; printf '#!/usr/bin/env bash\nif then\n' > "$d/tools/broken.sh"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: tooling tools/broken.sh: bash -n'; then ok "(y3) a syntax error in tooling -> quality FAILS (bash -n)"
else bad "(y3) bash -n failure must fail quality (exit $ST)"; fi
# (y4) a stale set (matches nothing) fails
d=$(new_fixture y4-stale docs '  (tooling (set :paths ("tools/*.sh" "gone/*.sh") :check "shell"))'); mktool "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: tooling stale: .*"gone/\*.sh" matches no file'; then ok "(y4) a tooling path matching no file is stale -> quality FAILS"
else bad "(y4) a stale tooling path must fail quality (exit $ST)"; fi
d=$(new_fixture y4b-stale-set docs '  (tooling (set :paths ("nothing/*.sh") :check "shell"))')
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'matches no file'; then ok "(y4) a set matching zero files -> quality FAILS"
else bad "(y4) an all-stale set must fail quality (exit $ST)"; fi
# (y5) an extension that does not fit its set's checker fails: a .rs in a shell set, a .sh in a js set
d=$(new_fixture y5-mismatch docs '  (tooling (set :paths ("tools/*") :check "shell"))'); mktool "$d"; printf 'fn main() {}\n' > "$d/tools/x.rs"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: tooling file tools/x.rs does not fit'; then ok "(y5) a .rs in a \"shell\" set -> quality FAILS"
else bad "(y5) an extension mismatch must fail quality (exit $ST)"; fi
d=$(new_fixture y5b-mismatch-js docs '  (tooling (set :paths ("tools/*.sh") :check "js"))'); mktool "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: tooling file tools/a.sh does not fit'; then ok "(y5) a .sh in a \"js\" set -> quality FAILS"
else bad "(y5) an extension mismatch (js) must fail quality (exit $ST)"; fi
# (y6) an unknown :check value is a shape error
d=$(new_fixture y6-unknown docs '  (tooling (set :paths ("tools/*.sh") :check "python"))'); mktool "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'is not one of: shell, js'; then ok "(y6) an unknown :check -> quality FAILS (shape error)"
else bad "(y6) an unknown :check must fail quality (exit $ST)"; fi
d=$(new_fixture y6b-shape docs '  (tooling (set :paths ("tools/*.sh")))'); mktool "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'needs exactly :paths and :check'; then ok "(y6) a set without :check -> quality FAILS (shape error)"
else bad "(y6) a malformed set must fail quality (exit $ST)"; fi
# (y7) a script outside any tooling set fails the docs-only claim, naming it
d=$(new_fixture y7-outside docs "$TL"); mktool "$d"; mkdir -p "$d/extra"; printf '#!/usr/bin/env bash\necho new\n' > "$d/extra/new.sh"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*extra/new\.sh' && ! has 'tools/a.sh *(\.|$)' && ! has 'EXEMPT'; then ok "(y7) a new script outside every tooling set defeats the docs-only claim, naming it"
else bad "(y7) a script outside tooling must defeat the docs claim (exit $ST)"; fi
# (y8) tooling is read through the parser: a commented-out clause declares nothing, and a commented stale set is ignored
d=$(new_fixture y8-commented docs "$TL"); mktool "$d"; mkdir -p "$d/extra"; printf '#!/usr/bin/env bash\necho new\n' > "$d/extra/new.sh"
sed -i 's#^  (tooling#  ;; (tooling (set :paths ("extra/*.sh") :check "shell"))\n  ;; (tooling (set :paths ("nothing/*.sh") :check "shell"))\n  (tooling#' "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*extra/new\.sh' && ! has 'matches no file'; then ok "(y8) a commented-out (tooling) covers nothing and a commented stale set is ignored (parser, not grep)"
else bad "(y8) comments must not declare tooling (exit $ST)"; fi
# (y9) js: a bun syntax check on *.js, *.mjs, *.cjs
JT='  (tooling (set :paths ("web/*.js" "web/*.mjs" "web/*.cjs") :check "js"))'
d=$(new_fixture y9-js docs "$JT"); mkdir -p "$d/web"; printf 'const x = 1;\n' > "$d/web/a.js"; printf 'export const y = 2;\n' > "$d/web/b.mjs"; printf 'module.exports = {};\n' > "$d/web/c.cjs"
run_quality "$d"
if [ "$ST" -eq 0 ] && has 'tooling: 3 file\(s\) checked, all passed'; then ok "(y9) js tooling: *.js, *.mjs and *.cjs pass a bun syntax check"
else bad "(y9) valid js tooling should pass (exit $ST)"; fi
d=$(new_fixture y9b-js-bad docs "$JT"); mkdir -p "$d/web"; printf 'const x = ;\n' > "$d/web/a.js"; printf 'export const y = 2;\n' > "$d/web/b.mjs"; printf 'module.exports = {};\n' > "$d/web/c.cjs"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: tooling web/a.js: bun syntax check'; then ok "(y9) a js syntax error in tooling -> quality FAILS"
else bad "(y9) a js syntax error must fail quality (exit $ST)"; fi
# (y10) the gate is not a docs-only feature and is never skipped: a library repo's bad tooling fails too
d=$(new_fixture y10-library docs "$TL"); mktool "$d"; printf '%s\n' '#!/usr/bin/env bash' "echo \$x" > "$d/tools/bad.sh"
sed -i 's/:archetype "docs"/:archetype "library"/' "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: tooling tools/bad.sh: shellcheck'; then ok "(y10) tooling is gated for every archetype (a library's bad script fails quality too)"
else bad "(y10) the tooling gate must not be docs-only (exit $ST)"; fi
# (y11) the checker missing is a FAIL, not a skip
d=$(new_fixture y11-no-shellcheck docs "$TL"); mktool "$d"
ns="$d/.noshellcheck"; mkdir -p "$ns"
for t in bash env sh just git grep sed find sort tr cut head tail wc cat dirname basename sha256sum mktemp rm mkdir printf cp sleep date awk uname timeout bun curl; do
    p="$(command -v "$t" 2>/dev/null || true)"; [[ -n "$p" ]] && ln -sf "$p" "$ns/$t"
done
if PATH="$ns" bash -c 'command -v shellcheck' >/dev/null 2>&1; then bad "(y11) precondition: shellcheck is still reachable"; else ok "(y11) precondition: the restricted PATH has no shellcheck"; fi
OUT="$(cd "$d" && env PATH="$ns" just quality 2>&1)"; ST=$?
if [ "$ST" -ne 0 ] && has 'shellcheck is not installed, and the gate is never skipped'; then ok "(y11) shellcheck missing -> quality FAILS (the tooling gate is never skipped)"
else bad "(y11) a missing checker must fail quality (exit $ST)"; fi
# (y12) a minted docs repo: the template's real machinery is declared tooling, not exempted
d=$(REAL=1 new_fixture y12-minted docs '  (tooling (set :paths ("scripts/*.sh" "build/just/*.sh") :check "shell"))')
run_quality "$d"
if [ "$ST" -eq 0 ] && grep -qx 'scripts/quality-policy.sh' "$d/.shlog" && grep -qx 'build/just/provision-lib.sh' "$d/.shlog" && has 'tooling: 3 file\(s\) checked'; then ok "(y12) a minted docs repo passes with its machinery declared as tooling (shellcheck ran on it)"
else bad "(y12) a minted docs repo with declared tooling should pass (exit $ST)"; printf '%s\n' "$OUT" | sed 's/N\/A for/N-A for/' | tail -8 >&2; fi
d=$(REAL=1 new_fixture y13-minted-undeclared docs)
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*quality-policy\.sh' && ! has 'EXEMPT'; then ok "(y13) the same repo WITHOUT a tooling clause -> FAILS naming scripts/quality-policy.sh"
else bad "(y13) undeclared machinery must defeat the docs claim (exit $ST)"; fi

# (y14) list forms: the grammar allows a separator after "(" (deed.abnf's own `list` does), so a compact
# `:paths ("a.sh")`, a spaced one and a multi-line one are the same declaration to the parser
for form in 'compact|(tooling (set :paths ("tools/*.sh") :check "shell"))' \
            'spaced|(tooling (set :paths ( "tools/*.sh" "tools/*.js" ) :check "shell"))' \
            'multiline|(tooling
    (set :paths (
        "tools/*.sh"
      )
      :check "shell"))'; do
    id="${form%%|*}"; clause="${form#*|}"
    d=$(new_fixture "y14-$id" docs "  $clause"); mktool "$d"
    case "$id" in spaced) printf 'const x = 1;\n' > "$d/tools/c.js" ;; esac
    run_quality "$d"
    if [ "$id" = spaced ]; then
        # a .js in a "shell" set is a mismatch: the point here is only that the SPACED form parses (no shape error)
        if has 'does not fit its set' && ! has 'unexpected deed shape' && ! has 'does not parse'; then ok "(y14) the spaced list form \"( … )\" parses (the .js in a shell set is then an ordinary mismatch)"
        else bad "(y14) the spaced list form must parse (exit $ST)"; fi
    elif [ "$ST" -eq 0 ] && has 'tooling: 2 file\(s\) checked, all passed'; then ok "(y14) the $id list form parses and passes"
    else bad "(y14) the $id list form should parse and pass (exit $ST)"; fi
done

# --- the default clause generator (scripts/tooling-default.sh) -------------------------------------------
gen="$REPO/scripts/tooling-default.sh"
tree="$WORK/z-tree"; mkdir -p "$tree/scripts" "$tree/tests/sub" "$tree/misc"
printf '#!/usr/bin/env bash\necho a\n' > "$tree/scripts/a.sh"; printf '#!/usr/bin/env bash\necho t\n' > "$tree/tests/sub/t.sh"
printf 'const x = 1;\n' > "$tree/scripts/x.js"; printf '#!/usr/bin/env bash\necho s\n' > "$tree/misc/other.sh"
clause="$(bash "$gen" "$tree")"
if printf '%s\n' "$clause" | grep -q '"scripts/\*\*/\*.sh"' && printf '%s\n' "$clause" | grep -q '"tests/\*\*/\*.sh"' \
   && printf '%s\n' "$clause" | grep -q '"scripts/\*\*/\*.js"' && ! printf '%s\n' "$clause" | grep -q 'build/just\|www/tests\|\.github'; then
    ok "(z1) the generator emits only the paths that match a file now (nothing stale)"
else bad "(z1) generator output: $clause"; fi
d=$(new_fixture z2-default docs "$clause"); cp -r "$tree/." "$d/"
rm -rf "$d/misc"
run_quality "$d"
if [ "$ST" -eq 0 ] && has 'tooling: 3 file\(s\) checked, all passed'; then ok "(z2) a docs repo carrying the generated default clause passes quality (the clause parses and every path matches)"
else bad "(z2) the generated clause should pass (exit $ST)"; printf '%s\n' "$OUT" | sed 's/N\/A for/N-A for/' | tail -6 >&2; fi
if [ "$(bash "$gen" --uncovered "$tree")" = "misc/other.sh" ]; then ok "(z3) --uncovered lists exactly the script no declared set covers"
else bad "(z3) --uncovered gave: $(bash "$gen" --uncovered "$tree")"; fi
mkdir -p "$WORK/z-empty"
if [ -z "$(bash "$gen" "$WORK/z-empty")" ]; then ok "(z4) a tree with no scripts yields no clause (never a stale one)"; else bad "(z4) empty tree must print nothing"; fi

# --- glob semantics: SHELL semantics, shared with plasma's rule (plasma#122) --------------------------------
# `*` / `?` / `[...]` never cross "/"; a `**` component matches zero or more directories.
mksub() { mkdir -p "$1/tools/sub"; printf '#!/usr/bin/env bash\necho a\n' > "$1/tools/a.sh"; printf '#!/usr/bin/env bash\necho x\n' > "$1/tools/sub/x.sh"; }
d=$(new_fixture g1-star docs '  (tooling (set :paths ("tools/*.sh") :check "shell"))'); mksub "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*tools/sub/x\.sh' && ! grep -qx 'tools/sub/x.sh' "$d/.shlog"; then ok "(g1) tools/*.sh does NOT cover tools/sub/x.sh: it is reported as a script outside tooling and the gate never ran on it"
else bad "(g1) '*' must not cross '/' (exit $ST)"; fi
d=$(new_fixture g2-globstar docs '  (tooling (set :paths ("tools/**/*.sh") :check "shell"))'); mksub "$d"
run_quality "$d"
if [ "$ST" -eq 0 ] && grep -qx 'tools/a.sh' "$d/.shlog" && grep -qx 'tools/sub/x.sh' "$d/.shlog"; then ok "(g2) tools/**/*.sh covers tools/a.sh (zero components) and tools/sub/x.sh, and the gate ran on both"
else bad "(g2) '**' must match zero or more directories (exit $ST)"; fi
d=$(new_fixture g3-qmark docs '  (tooling (set :paths ("tools/?.sh") :check "shell"))'); mksub "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*tools/sub/x\.sh'; then ok "(g3) '?' does not cross '/' either"
else bad "(g3) '?' must not cross '/' (exit $ST)"; fi
d=$(new_fixture g4-bracket docs '  (tooling (set :paths ("tools/[a-c].sh") :check "shell"))'); mksub "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*tools/sub/x\.sh' && grep -qx 'tools/a.sh' "$d/.shlog"; then ok "(g4) '[a-c]' matches tools/a.sh and does not cross '/'"
else bad "(g4) bracket globs follow shell semantics (exit $ST)"; fi
d=$(new_fixture g5-dot docs '  (tooling (set :paths ("tools/*.sh") :check "shell"))'); mktool "$d"; printf '#!/usr/bin/env bash\necho h\n' > "$d/tools/.hidden.sh"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:.*tools/\.hidden\.sh'; then ok "(g5) '*' does not match a leading dot: a hidden script is outside tooling (the cautious reading)"
else bad "(g5) a dotfile must not be silently covered (exit $ST)"; fi
# typed errors, the same set plasma rejects
for case in \
  'e1|(tooling (set :paths () :check "shell"))|non-empty list of strings' \
  'e2|(tooling (set :paths "tools/*.sh" :check "shell"))|non-empty list of strings' \
  'e3|(tooling (set :paths ("/etc/x.sh") :check "shell"))|relative and inside the repository' \
  'e4|(tooling (set :paths ("tools/../x.sh") :check "shell"))|relative and inside the repository' \
  'e5|(tooling (set :paths ("tools/*.sh") :check "shell")) (tooling (set :paths ("tools/*.sh") :check "shell"))|appears more than once' \
  'e6|(tooling (set :paths ("") :check "shell"))|relative and inside the repository'; do
    id="${case%%|*}"; rest="${case#*|}"; clause="${rest%|*}"; want="${rest##*|}"
    d=$(new_fixture "g-$id" docs "  $clause"); mktool "$d"
    run_quality "$d"
    if [ "$ST" -ne 0 ] && has "$want" && ! has 'EXEMPT'; then ok "($id) typed error -> quality FAILS: $want"
    else bad "($id) '$clause' must fail with: $want (exit $ST)"; fi
done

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
sed -i '3i ;; the docs shape would be :archetype "docs" but this repo is not it' "$d/.machine_readable/descriptiles/provisioning_praxis.deed"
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
    sed 's/; echo "result-protocol: 1"//; s/^  printf .PROVISION-RESULT.*$/  :/' "$REPO/build/just/provision-lib.sh" > "$WORK/engine-$1.sh"
    rm -f "$t/build/just/provision-lib.sh"; ln -s "$WORK/engine-$1.sh" "$t/build/just/provision-lib.sh"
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
sed 's/^  deed-get)  .*$//' "$REPO/build/just/provision-lib.sh" > "$WORK/engine-q.sh"
rm -f "$d/build/just/provision-lib.sh"; ln -s "$WORK/engine-q.sh" "$d/build/just/provision-lib.sh"
run_quality "$d"
if [ "$ST" -ne 0 ] && has "cannot read the provisioning deed's :archetype" && ! has 'EXEMPT'; then ok "(q) an engine without deed-get -> FAILS closed"
else bad "(q) a too-old engine must fail closed (exit $ST)"; fi

# --- (w) the DEFAULT tooling clause, written the way repo-init writes it (scripts/tooling-default.sh --into) ---
# A docs-only repository that carries the template's own shell must be declared docs-only AND declare that
# shell as tooling. The fixture holds a copy of every shell/js file the template tracks, at its own path
# (so the clause is the one a mint of this template writes), under :archetype "docs". Nothing else is faked:
# the policy, the pinned parser and shellcheck are the real ones, and the shellcheck shim logs each file.
copy_template_tooling() { # DIR — every tracked shell/js file, at its own path, never overwriting what the fixture holds
    local dir="$1" p
    # .shellcheckrc is part of what a mint carries (root allowlist): without it shellcheck cannot follow `source=`.
    cp "$REPO/.shellcheckrc" "$dir/.shellcheckrc"
    while IFS= read -r -d '' p; do
        [[ -f "$REPO/$p" && ! -L "$REPO/$p" ]] || continue
        mkdir -p "$dir/$(dirname "$p")"
        [[ -e "$dir/$p" ]] || cp "$REPO/$p" "$dir/$p"
    done < <(git -C "$REPO" ls-files -z -- '*.sh' '*.js' '*.mjs' '*.cjs')
}
PRAXIS_REL=.machine_readable/descriptiles/provisioning_praxis.deed
d=$(REAL=1 new_fixture w1-default docs); copy_template_tooling "$d"
if (cd "$d" && bash scripts/tooling-default.sh --into "$PRAXIS_REL" .) > "$WORK/w1.into" 2>&1 \
   && [[ -z "$(cd "$d" && bash scripts/tooling-default.sh --uncovered .)" ]]; then
    ok "(w1) tooling-default.sh --into writes the clause, and no shell/js of the template is left uncovered"
else bad "(w1) --into must write the clause and cover every shell/js file"; cat "$WORK/w1.into" >&2; fi
run_quality "$d"
declared_n="$(cd "$d" && find . -type f -name '*.sh' ! -path './.shim/*' | wc -l)"
logged_n="$(sort -u "$d/.shlog" 2>/dev/null | wc -l)"
if [ "$ST" -eq 0 ] && has 'tooling: [0-9]+ file\(s\) checked, all passed' && has 'EXEMPT: ' && [ "$logged_n" -eq "$declared_n" ]; then
    ok "(w1) the default clause makes a docs repo carrying the template's shell pass quality; shellcheck really ran on ${logged_n} file(s) (log asserted)"
else bad "(w1) a docs repo with the default tooling clause should pass quality (exit $ST; shellcheck logged ${logged_n} of ${declared_n})"; printf '%s\n' "$OUT" | tail -8 >&2; fi
# every file the clause matched was handed to shellcheck: the log names each *.sh the clause covers (a sample that cannot be luck)
miss=0
for p in scripts/quality-policy.sh tests/quality-gate-test.sh build/just/provision-lib.sh session/dispatch.sh benches/template_bench.sh .claude/hooks/session-start.sh features/ssg/ssg-bootstrap.sh; do
    grep -qx -- "$p" "$d/.shlog" || { miss=1; echo "  not shellchecked: $p" >&2; }
done
if [ "$miss" -eq 0 ]; then ok "(w1) the five shell files outside the old default globs are shellchecked, with scripts/ and tests/"; else bad "(w1) a covered file was not shellchecked"; fi
# control: the SAME tree without the clause is NOT docs-only (shell is code to the scan), so the clause is what makes z1 pass
d=$(REAL=1 new_fixture w2-noclause docs); copy_template_tooling "$d"
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'contradiction:' && ! has 'EXEMPT'; then ok "(w2) control: the same tree without the (tooling) clause fails the docs claim"
else bad "(w2) without the clause the shell must count as code (exit $ST)"; fi
# control: a script that fails shellcheck, once declared, fails quality naming the file
d=$(REAL=1 new_fixture w3-broken docs); copy_template_tooling "$d"
(cd "$d" && bash scripts/tooling-default.sh --into "$PRAXIS_REL" . >/dev/null)
printf '%s\n' '#!/usr/bin/env bash' "rm -rf \$UNQUOTED/x" > "$d/scripts/zz-broken.sh"   # matched by the declared scripts/**/*.sh
run_quality "$d"
if [ "$ST" -ne 0 ] && has 'FAIL: tooling scripts/zz-broken\.sh: shellcheck'; then ok "(w3) control: a declared script that fails shellcheck fails quality, naming it"
else bad "(w3) a failing declared script must fail quality (exit $ST)"; fi
# --into: idempotent, keeps an existing declaration, refuses a deed it cannot extend (and writes nothing)
d="$WORK/w4"; mkdir -p "$d/tools"; printf '#!/usr/bin/env bash\necho a\n' > "$d/tools/a.sh"
mkdir -p "$d/scripts"; cp "$REPO/scripts/tooling-default.sh" "$d/scripts/"
printf '(praxis-deed\n  :archetype "docs"\n  :opsm-note "")\n' > "$d/p.deed"
(cd "$d" && bash scripts/tooling-default.sh --into p.deed . >/dev/null); cp "$d/p.deed" "$d/p.once"
(cd "$d" && bash scripts/tooling-default.sh --into p.deed . >/dev/null)
if cmp -s "$d/p.deed" "$d/p.once" && [ "$(grep -c '^  (tooling' "$d/p.deed")" -eq 1 ]; then ok "(w4) --into is idempotent: a second run keeps the declaration, byte for byte"
else bad "(w4) --into must not declare tooling twice"; fi
printf '(praxis-deed\n  :archetype "docs"\n  (tooling (set :paths ("tools/*.sh") :check "shell"))\n  :opsm-note "")\n' > "$d/q.deed"; cp "$d/q.deed" "$d/q.once"
(cd "$d" && bash scripts/tooling-default.sh --into q.deed . >/dev/null)
if cmp -s "$d/q.deed" "$d/q.once"; then ok "(w4) an existing (tooling …) declaration is kept as the owner wrote it"; else bad "(w4) an existing declaration must not be rewritten"; fi
printf '(praxis-deed\n  :archetype "docs"\n  :opsm-note "") ;; trailing comment\n' > "$d/r.deed"; cp "$d/r.deed" "$d/r.once"
(cd "$d" && bash scripts/tooling-default.sh --into r.deed . >/dev/null 2>&1); rc=$?
if [ "$rc" -eq 3 ] && cmp -s "$d/r.deed" "$d/r.once"; then ok "(w4) a deed whose last line has a trailing comment is refused (exit 3) and left untouched"
else bad "(w4) an unextendable deed must be refused without a write (exit $rc)"; fi
printf '(praxis-deed\n  :archetype "docs")\n' > "$d/s.deed"; cp "$d/s.deed" "$d/s.once"; mkdir -p "$d/none"
(cd "$d/none" && bash "$d/scripts/tooling-default.sh" --into "$d/s.deed" . >/dev/null 2>&1)
if cmp -s "$d/s.deed" "$d/s.once"; then ok "(w4) a tree with no scripts declares nothing and writes nothing"; else bad "(w4) nothing to declare must write nothing"; fi

echo ""
if [ "$FAILS" -ne 0 ]; then echo "quality-gate-test: ${FAILS} of ${CASES} checks FAILED" >&2; exit 1; fi
echo "quality-gate-test: ${CASES} checks passed"
