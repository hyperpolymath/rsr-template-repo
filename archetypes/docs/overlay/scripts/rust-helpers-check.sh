#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: {{CURRENT_YEAR}} {{AUTHOR}} ({{OWNER}}) <{{AUTHOR_EMAIL}}>
#
# rust-helpers-check.sh — the real checks behind the `scripts` workspace of a
# documentation-only repository (the docs archetype of rsr-template-repo).
#
# scripts/*.rs are single-file, std-only Rust helpers the mint and the gates run
# (scripts/rust-tool.sh compiles each with `rustc -O` on demand). They are the
# one body of product code such a repository keeps, so `just quality` gates them as
# a declared workspace (docs/SETUP.adoc#docs-only), and this script is what each
# verb of that workspace's provisioning_praxis.deed runs. Nothing here is N/A: a
# missing tool, a missing helper or a failed check is a failure.
#
#   fmt-check   rustfmt --check on every scripts/*.rs
#   lint        clippy -D warnings on every scripts/*.rs
#   build       rustc -O on every scripts/*.rs, as scripts/rust-tool.sh builds them
#   test        build, then one behaviour check per helper on a throwaway fixture
#               (each with a control that must fail, so a check cannot pass vacuously)
#
# Usage: bash scripts/rust-helpers-check.sh fmt-check|lint|build|test
# Exit:  0 every check held | 1 a check failed or a tool is missing | 2 usage
set -uo pipefail

verb="${1:-}"
case "$verb" in fmt-check|lint|build|test) ;; *) echo "usage: rust-helpers-check.sh fmt-check|lint|build|test" >&2; exit 2 ;; esac

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(cd "$here/.." && pwd)"
shopt -s nullglob
helpers=("$here"/*.rs)
[ "${#helpers[@]}" -gt 0 ] || { echo "FAIL: no scripts/*.rs: a declared code workspace holds no code (stale declaration)" >&2; exit 1; }

work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
fails=0
bad() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
need() { command -v "$1" >/dev/null 2>&1 || { echo "FAIL: '$1' is required for '$verb' and is not on PATH (not skipping)" >&2; exit 1; }; }

build_all() {
    need rustc
    local f n
    for f in "${helpers[@]}"; do
        n="$(basename "$f" .rs)"
        if rustc -O -o "$work/$n" "$f" 2>"$work/$n.err"; then echo "  built  $n"
        else bad "rustc -O $n.rs"; sed 's/^/        /' "$work/$n.err" >&2; fi
    done
}

# expect_rc NAME WANT_RC CMD... — run a built helper; its exit status must be WANT_RC.
expect_rc() {
    local name="$1" want="$2" got=0
    shift 2
    "$@" >"$work/out" 2>&1 || got=$?
    if [ "$got" -eq "$want" ]; then echo "  ok     $name (exit $got)"
    else bad "$name: exit $got, wanted $want"; sed 's/^/        /' "$work/out" >&2; fi
}

behaviours() {
    local b="$work" d="$work/fx"
    mkdir -p "$d"

    # prune-dependabot-ecosystems: keeps only the named ecosystem; refuses to empty the list.
    printf 'version: 2\nupdates:\n  - package-ecosystem: "cargo"\n    directory: "/"\n  - package-ecosystem: "github-actions"\n    directory: "/"\n' > "$d/dependabot.yml"
    cp "$d/dependabot.yml" "$d/dependabot.kept"
    expect_rc "prune-dependabot-ecosystems keeps one ecosystem" 0 "$b/prune-dependabot-ecosystems" "$d/dependabot.yml" github-actions
    if grep -q 'github-actions' "$d/dependabot.yml" && ! grep -q 'cargo' "$d/dependabot.yml"; then echo "  ok     prune-dependabot-ecosystems dropped the unselected ecosystem"
    else bad "prune-dependabot-ecosystems did not drop 'cargo' and keep 'github-actions'"; fi
    cp "$d/dependabot.kept" "$d/dependabot.empty"
    # It refuses by leaving the file untouched and saying so (exit 0): assert both.
    expect_rc "control: prune-dependabot-ecosystems runs on an empty-result request" 0 "$b/prune-dependabot-ecosystems" "$d/dependabot.empty" no-such-ecosystem
    grep -q 'refusing to prune every entry' "$work/out" || bad "prune-dependabot-ecosystems did not say it refused to empty the list"
    cmp -s "$d/dependabot.kept" "$d/dependabot.empty" || bad "prune-dependabot-ecosystems rewrote the file it refused to prune"

    # strip-instruction-blocks: removes only an instruction comment; an SPDX comment survives.
    # The marker is assembled here: written whole, this very file would hold an instruction block.
    marker='TEMPLATE'' INSTRUCTIONS'
    printf '<!-- SPDX-License-Identifier: MPL-2.0 -->\n<!-- %s: delete this -->\nkept prose\n' "$marker" > "$d/page.adoc"
    expect_rc "strip-instruction-blocks runs" 0 "$b/strip-instruction-blocks" "$d/page.adoc"
    if grep -q 'SPDX-License-Identifier' "$d/page.adoc" && grep -q 'kept prose' "$d/page.adoc" && ! grep -q "$marker" "$d/page.adoc"; then
        echo "  ok     strip-instruction-blocks removed the instruction block and kept the rest"
    else bad "strip-instruction-blocks result is wrong: $(tr '\n' '|' < "$d/page.adoc")"; fi

    # merge-actions-lock: unions entries, is idempotent, and refuses a conflicting entry.
    printf "# h\nversion: 'v0.0.3'\nworkflows:\n    '.github/workflows/a.yml': []\n" > "$d/lock.base"
    printf "# h\nversion: 'v0.0.3'\nworkflows:\n    '.github/workflows/b.yml':\n        - 'actions/checkout@v7.0.1'\n" > "$d/lock.frag"
    printf "# h\nversion: 'v0.0.3'\nworkflows:\n    '.github/workflows/a.yml':\n        - 'actions/checkout@v7.0.1'\n" > "$d/lock.conflict"
    expect_rc "merge-actions-lock merges a fragment" 0 "$b/merge-actions-lock" "$d/lock.base" "$d/lock.frag"
    if grep -q 'a\.yml' "$d/lock.base" && grep -q 'b\.yml' "$d/lock.base"; then echo "  ok     merge-actions-lock kept both entries"
    else bad "merge-actions-lock lost an entry"; fi
    cp "$d/lock.base" "$d/lock.once"
    expect_rc "merge-actions-lock second merge" 0 "$b/merge-actions-lock" "$d/lock.base" "$d/lock.frag"
    cmp -s "$d/lock.base" "$d/lock.once" || bad "merge-actions-lock is not idempotent"
    expect_rc "control: merge-actions-lock refuses a conflicting entry" 1 "$b/merge-actions-lock" "$d/lock.base" "$d/lock.conflict"

    # edict-run: a rule that holds exits 0; the same rule against broken state is a blocking violation (1).
    printf '(contractile-deed\n  :schema-version "1.0.0"\n  :canonical-name "t"\n  :verb must\n  (rule :id "r"\n    :text "t"\n    (applies-when (chora (lineage :type standalone)))\n    (requires (state (status :phase active)))))\n' > "$d/Mustfile.deed"
    printf '(repo-deed\n  :schema-version "1.0.0"\n  :canonical-name "t"\n  (lineage :type standalone))\n' > "$d/chora.deed"
    printf '(descriptile-deed\n  :schema-version "1.0.0"\n  :canonical-name "t"\n  (status :phase active))\n' > "$d/state.holds"
    printf '(descriptile-deed\n  :schema-version "1.0.0"\n  :canonical-name "t"\n  (status :phase dormant))\n' > "$d/state.broken"
    expect_rc "edict-run: a holding rule" 0 "$b/edict-run" "$d/chora.deed" "$d/Mustfile.deed" "$d/state.holds"
    expect_rc "control: edict-run blocks on a violated rule" 1 "$b/edict-run" "$d/chora.deed" "$d/Mustfile.deed" "$d/state.broken"
}

case "$verb" in
    fmt-check)
        need rustfmt
        # shellcheck disable=SC2310
        rustfmt --check "${helpers[@]}" || bad "rustfmt --check"
        ;;
    lint)
        need clippy-driver
        for f in "${helpers[@]}"; do
            clippy-driver -D warnings --emit=metadata -o "$work/$(basename "$f" .rs).rmeta" "$f" || bad "clippy -D warnings $(basename "$f")"
        done
        ;;
    build) build_all ;;
    test)  build_all; [ "$fails" -eq 0 ] && behaviours ;;
esac

if [ "$fails" -ne 0 ]; then echo "rust-helpers-check $verb: $fails check(s) FAILED" >&2; exit 1; fi
echo "rust-helpers-check $verb: ok ($root, ${#helpers[@]} helper(s))"
