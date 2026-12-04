#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# julia_mint_test.sh — e2e: the julia-library overlay mints a working package.
#
# Exercise the real repo-init recipe on a snapshot of the working tree, then
# check the generated workflows, package, formatter, docs and JET analysis.
#
# Owner rulings exercised here (2026-09-19):
#   D7  - the package uuid is generated at mint (stable UUIDv8 profile C)
#   D6  - the minted workflows are lock-SSOT compliant (the archetype's
#         lock fragment merges into the spine's actions.lock)
#
# Usage:
#   JULIA_BIN=/path/to/julia bash tests/e2e/julia_mint_test.sh
#   (JULIA_BIN defaults to `julia` on PATH; the estate runner pins it via
#    julia-actions/setup-julia)

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/../.." && pwd)"
OVERLAY="$REPO_DIR/archetypes/julia-library/overlay"
JULIA="${JULIA_BIN:-julia}"
WORK="$(mktemp -d "${SCRATCH:-${TMPDIR:-/tmp}}/julia-mint-test.XXXXXX")" || exit 1
SCRATCH="$WORK/child"
trap 'rm -rf "$WORK"' EXIT

PASS=0; FAIL=0
# Print the assertion description in $1 and increment the global PASS count.
ok()   { echo "  PASS: $1"; PASS=$((PASS+1)); }
# Print the assertion description in $1 and increment FAIL without exiting,
# allowing subsequent assertions to run before the final failure summary.
bad()  { echo "  FAIL: $1"; FAIL=$((FAIL+1)); }

command -v "$JULIA" >/dev/null 2>&1 || { echo "SKIP: no julia binary (JULIA_BIN)"; exit 0; }
[ -d "$OVERLAY" ] || { echo "FAIL: overlay not found at $OVERLAY"; exit 1; }

# Keep the bounded UUID/timeout checks and the real formatter regression
# controls reachable from this acceptance entry point.
if bash "$REPO_DIR/tests/workflows/julia_library_test.sh"; then
    ok "UUID generator branches and Julia CI timeouts"
else
    bad "UUID generator branches or Julia CI timeouts"
fi
if JULIA_BIN="$JULIA" bash "$REPO_DIR/tests/e2e/julia_fmt_test.sh"; then
    ok "shipped formatting command (positive and negative controls)"
else
    bad "shipped formatting command"
fi

# Give the template and child distinct histories, as GitHub template generation does.
template="$WORK/template"
mkdir -p "$template" "$SCRATCH" || exit 1
(cd "$REPO_DIR" && git ls-files -z --cached --others --exclude-standard |
    while IFS= read -r -d '' path; do
        if [[ -e "$path" || -L "$path" ]]; then printf '%s\0' "$path"; fi
    done | tar -cf - --null -T -) | tar -xf - -C "$template" || exit 1
snapshot() {
    git -C "$1" init -qb main && git -C "$1" add -A &&
        git -C "$1" -c user.name=fixture -c user.email=fixture@example.org \
            -c commit.gpgsign=false commit -qm "$2"
}
snapshot "$template" "Template under test" || exit 1
git -C "$template" checkout-index -a --prefix="$SCRATCH/" || exit 1
snapshot "$SCRATCH" "Initial commit" || exit 1
cd "$SCRATCH" || exit 1
git remote add origin https://github.com/hyperpolymath/mintcheck.git || exit 1
export OWNER=hyperpolymath REPO=mintcheck PROJECT_NAME=MintCheck
if ! RSR_TEMPLATE_URL="$template" RSR_NON_INTERACTIVE=1 \
    AUTHOR="Fixture Author" AUTHOR_EMAIL=fixture@example.org \
    PROJECT_DESCRIPTION="Julia package mint control" just repo-init julia-library </dev/null; then
    bad "the real Julia mint failed"
    exit 1
fi
for f in Project.toml src/MintCheck.jl build/proofs/Containerfile .github/workflows/julia-ci.yml .github/workflows/julia-docs.yml; do
    [[ -f "$f" ]] || { bad "mint did not produce $f"; exit 1; }
done
if grep -Eq '^src/interface([/]|[|])' verification/proofs/idris2/MANIFEST; then
    bad "proof manifest still requires the explicitly removed interface"
fi
if ! grep -Fq '.machine_readable/coaptation/core|Coaptation.idr|gated|' verification/proofs/idris2/MANIFEST; then
    bad "pruning the interface removed a retained proof obligation"
fi
if bash scripts/check-lock-sync.sh .github/workflows; then ok "merged actions.lock passes check-lock-sync"
else bad "lockfile coverage gap"; fi

# Verify the merged child lock with the same frozen verifier used by CI.
lock_bin="${GH_ACTIONS_LOCK_BIN:-gh-actions-lock}"
if "$lock_bin" --verify --no-interactive; then
    ok "GitHub's resolver accepts the merged Julia workflow lock"
else
    bad "official lock verification failed (install the CI-pinned gh-actions-lock)"
fi

if "$JULIA" --project=docs -e 'using Pkg; Pkg.develop(path=pwd()); Pkg.instantiate()' \
    && "$JULIA" --project=docs docs/make.jl && [ -s docs/build/index.html ]; then
    ok "Documenter builds the child site with doctests"
else
    bad "the minted Documenter site failed to build"
fi

# ── 5. Pkg.instantiate + Pkg.test (Test + Aqua) ────────────────────────
if "$JULIA" --project=. -e 'using Pkg; Pkg.instantiate(); Pkg.precompile()' >/tmp/julia-mint-inst.log 2>&1; then
    ok "Pkg.instantiate"
else
    bad "Pkg.instantiate (see /tmp/julia-mint-inst.log)"; tail -5 /tmp/julia-mint-inst.log
fi
if "$JULIA" --project=. -e 'using Pkg; Pkg.test()' >/tmp/julia-mint-test.log 2>&1; then
    ok "Pkg.test (Test + Aqua)"
else
    bad "Pkg.test (see /tmp/julia-mint-test.log)"; tail -8 /tmp/julia-mint-test.log
fi

# ── 6. uuid derivation (D7) ────────────────────────────────────────────
MINTED_UUID=$(sed -n 's/^uuid = "\(.*\)".*/\1/p' Project.toml | head -1)
if [ "$MINTED_UUID" = b4839a75-05b9-8c83-a497-2aa751ab7f19 ] \
    && [[ "$MINTED_UUID" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-8[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$ ]]; then
    ok "package uuid is the expected UUIDv8 profile C identity"
else
    bad "package uuid derivation"
fi
# The UUID generator's deterministic branches are covered above by julia_library_test.sh.

# ── 7. JET analysis — the SHIPPED invocation, actually executed ────────
#
# Issue #202: the overlay emitted `JET.test_package(path=".", julia_version="1")`
# — the path/string form REMOVED in JET v0.12.0. It threw MethodError before
# analysing anything, and nothing in this repository ever executed it, so it
# shipped to every minted Julia repo. Syntax-checking the YAML could not catch
# it; only running it can.
#
# Both controls are mandatory:
#   positive — the clean minted package passes.
#   negative — an injected inference error IS detected. If the negative control
#              passes, this test is vacuous and its "PASS" means nothing.
#
# JET goes in its own environment so the package's Project.toml is untouched,
# mirroring what the shipped workflow now does.
JET_PKG=$(sed -n 's/^name = "\([^"]*\)".*/\1/p' Project.toml | head -1)
JET_SRC="src/${JET_PKG}.jl"
JET_ENV="$SCRATCH/.jet-env"

# Provision JET 0.12 in JET_ENV, develop the fixture package from SCRATCH,
# and run test_package on JET_PKG; return Julia's status for the controls below.
run_jet() {
    "$JULIA" -e "
        using Pkg
        Pkg.activate(\"$JET_ENV\")
        Pkg.develop(path=\"$SCRATCH\")
        Pkg.add(Pkg.PackageSpec(name=\"JET\", version=\"0.12\"))
        using ${JET_PKG}, JET
        if !hasmethod(JET.test_package, (Module,))
            error(\"JET \", pkgversion(JET),
                  \" has no test_package(::Module); the overlay pins an API that moved\")
        end
        JET.test_package(${JET_PKG})
    "
}

if [ -n "$JET_PKG" ] && [ -f "$JET_SRC" ]; then
    # positive control
    if run_jet >/tmp/julia-mint-jet.log 2>&1; then
        ok "JET: clean package passes (positive control)"
    else
        bad "JET: clean package failed — inspect; if this is an API/infra failure it is NOT a findings failure"
        tail -12 /tmp/julia-mint-jet.log | sed 's/^/      /'
    fi

    # negative control — inject a concrete inference error INSIDE the module.
    # Inside a function body, so the module still loads and JET can analyse it;
    # a bare top-level call would throw at load time and prove nothing.
    cp "$JET_SRC" "$JET_SRC.bak"
    sed -i '/^end # module/i neg_control() = "string" + 1' "$JET_SRC"
    if run_jet >/tmp/julia-mint-jet-neg.log 2>&1; then
        bad "JET: injected inference error was NOT detected — this canary cannot fail, so its PASS is vacuous"
    else
        ok "JET: injected inference error detected (negative control)"
    fi
    mv "$JET_SRC.bak" "$JET_SRC"
else
    bad "JET: could not locate the minted package module (name=${JET_PKG:-<none>}, src=$JET_SRC)"
fi

echo
echo "julia mint test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
