#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# mint_tools_preflight_test.sh — `just repo-init` must refuse, before writing
# anything, when nickel or a KYAML-capable yq is missing. It used to fail after
# rewriting 100+ files. Each control has a failing and a passing fixture:
#   1. scripts/check-mint-tools.sh: no nickel            -> exit 1, names nickel
#   2. scripts/check-mint-tools.sh: old/non-KYAML yq     -> exit 1, names yq
#   3. scripts/check-mint-tools.sh: both missing         -> exit 1, names both
#   4. scripts/check-mint-tools.sh: both present         -> exit 0
#   4a. just too old (1.40, 1.21), unreadable or absent  -> exit 1, names just and >= 1.42.0
#   4b. just exactly at the floor, or newer                 -> accepted
#   5. just repo-init, both missing                      -> non-zero, tree unchanged
# Control 5 needs a mintable tree (the template itself); in a minted child it is
# reported as not run, never as a pass.
#
# Usage: bash tests/workflows/mint_tools_preflight_test.sh
set -uo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
fails=0
ok()  { printf '  PASS  %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fails=$((fails + 1)); }

# A PATH holding every tool on the caller's PATH EXCEPT yq, nickel and just, so a
# fixture decides alone whether any exists. The real just is kept aside for
# control 5, which runs the recipe.
base="$work/base"; mkdir -p "$base"
IFS=: read -ra _dirs <<<"$PATH"
for d in "${_dirs[@]}"; do
    [ -d "$d" ] || continue
    for f in "$d"/*; do
        n="${f##*/}"
        case "$n" in yq|nickel|just) continue ;; esac
        [ -x "$f" ] && [ ! -e "$base/$n" ] && ln -s "$f" "$base/$n"
    done
done
fake() { # fake DIR NAME BODY
    mkdir -p "$1"; printf '#!/bin/sh\n%s\n' "$3" > "$1/$2"; chmod +x "$1/$2"
}
fake "$work/good" yq "case \"\$1\" in --version) echo \"yq (https://github.com/mikefarah/yq/) version v4.53.3\"; exit 0 ;; esac; cat >/dev/null; exit 0"   # models mikefarah yq
fake "$work/good" nickel 'exit 0'
fake "$work/oldyq" yq 'exit 1'          # a yq that cannot write KYAML
fake "$work/foreignyq" yq "case \"\$1\" in --version) echo \"yq 3.4.1\"; exit 0 ;; esac; cat >/dev/null; exit 0"   # writes KYAML but is not mikefarah yq
fake "$work/justok" just 'echo "just 1.42.0"'            # exactly the floor (read from build\/just\/provision.just)
fake "$work/justnew" just 'echo "just 1.49.3"'           # newer, and a 2-digit minor beats a string compare
fake "$work/just140" just 'echo "just 1.40.0"'           # measured: fails to parse the Justfile at line 102
fake "$work/just121" just 'echo "just 1.21.0"'           # Ubuntu apt: the report from consent-aware-inspector#2
fake "$work/just19" just 'echo "just 1.9.0"'             # string compare would call 1.9 > 1.42
fake "$work/justbad" just 'echo "garbage"'               # no readable version
realjust="$(command -v just 2>/dev/null || true)"

# Drive both tool requirements from a fixture. A Julia child intentionally
# has no container config, so its working tree cannot exercise the yq check.
fixture="$work/fixture"
mkdir -p "$fixture/scripts" "$fixture/build/container" "$fixture/.machine_readable/arrival-pack"
cp "$repo/scripts/format-container-kyaml.sh" "$fixture/scripts/" || exit 1
touch "$fixture/.machine_readable/arrival-pack/generate.sh"
printf 'services: {}\n' > "$fixture/build/container/compose.yaml"

check() { # check PATHDIRS... -> runs the script with PATH=<dirs>:justok:base
    local p="$work/justok:$base"; for d in "$@"; do p="$d:$p"; done
    PATH="$p" bash "$repo/scripts/check-mint-tools.sh" "$fixture" 2>&1
}

mkdir -p "$work/yqonly"; cp "$work/good/yq" "$work/yqonly/"
out="$(check "$work/yqonly")"; st=$?
if [ "$st" -ne 0 ] && grep -q 'nickel' <<<"$out" && ! grep -q '  - yq' <<<"$out"; then ok "no nickel: refused, nickel named"; else bad "no nickel: expected exit 1 naming only nickel (got $st): $out"; fi

mkdir -p "$work/nickelonly"; cp "$work/good/nickel" "$work/nickelonly/"
out="$(check "$work/nickelonly")"; st=$?
if [ "$st" -ne 0 ] && grep -q '  - yq' <<<"$out" && ! grep -q '  - nickel' <<<"$out"; then ok "no yq: refused, yq named"; else bad "no yq: expected exit 1 naming only yq (got $st): $out"; fi

mkdir -p "$work/oldyq2"; cp "$work/oldyq/yq" "$work/oldyq2/"; cp "$work/good/nickel" "$work/oldyq2/"
out="$(check "$work/oldyq2")"; st=$?
if [ "$st" -ne 0 ] && grep -q '  - yq' <<<"$out" && grep -q '>= ' <<<"$out"; then ok "old yq: refused, required version printed"; else bad "old yq: expected exit 1 naming yq and a version (got $st): $out"; fi

mkdir -p "$work/foreignyq2"; cp "$work/foreignyq/yq" "$work/foreignyq2/"; cp "$work/good/nickel" "$work/foreignyq2/"
out="$(check "$work/foreignyq2")"; st=$?
if [ "$st" -ne 0 ] && grep -q "  - yq" <<<"$out" && ! grep -q "  - nickel" <<<"$out"; then ok "foreign yq (not mikefarah): refused, yq named"; else bad "foreign yq: expected exit 1 naming only yq (got $st): $out"; fi

out="$(check)"; st=$?
if [ "$st" -ne 0 ] && grep -q '  - yq' <<<"$out" && grep -q '  - nickel' <<<"$out" && grep -q 'mise' <<<"$out"; then ok "both missing: every missing tool listed, provision named"; else bad "both missing: expected both named (got $st): $out"; fi

out="$(check "$work/good")"; st=$?
if [ "$st" -eq 0 ]; then ok "both present: accepted"; else bad "both present: expected exit 0 (got $st): $out"; fi

# A tree without container configs has no yq requirement. Retain the nickel
# probe so a blanket preflight skip cannot make this control pass.
mv "$fixture/build/container/compose.yaml" "$work/saved-compose.yaml"
out="$(check "$work/nickelonly")"; st=$?
if [ "$st" -eq 0 ]; then ok "no container config: yq is optional"; else bad "absent configs required yq: $out"; fi
out="$(check)"; st=$?
if [ "$st" -eq 1 ] && grep -q '  - nickel' <<<"$out" && ! grep -q '  - yq' <<<"$out"; then
    ok "no container config: missing nickel is still reported"
else bad "absent configs changed the nickel requirement: $out"; fi
mv "$work/saved-compose.yaml" "$fixture/build/container/compose.yaml"

# 4a. A just below the floor, unreadable, or absent is refused, and named with the minimum.
for v in just140 just121 just19; do
    mkdir -p "$work/co-$v"; cp "$work/good/yq" "$work/good/nickel" "$work/co-$v/"
    out="$(check "$work/$v" "$work/co-$v")"; st=$?
    if [ "$st" -ne 0 ] && grep -q '  - just' <<<"$out" && grep -q '>= 1.42.0' <<<"$out" && grep -q 'too old' <<<"$out" && ! grep -q '  - yq\|  - nickel' <<<"$out"; then
        ok "$v: refused, just and the minimum (>= 1.42.0) named, nothing else"
    else bad "$v: expected exit 1 naming only just and >= 1.42.0 (got $st): $out"; fi
done
mkdir -p "$work/co-bad"; cp "$work/good/yq" "$work/good/nickel" "$work/co-bad/"
out="$(check "$work/justbad" "$work/co-bad")"; st=$?
if [ "$st" -ne 0 ] && grep -q '  - just: could not read a version' <<<"$out"; then ok "unreadable just --version: refused"; else bad "unreadable version: expected refusal (got $st): $out"; fi
# No just on PATH at all (check() always puts justok first, so build the PATH by hand).
mkdir -p "$work/co-none"; cp "$work/good/yq" "$work/good/nickel" "$work/co-none/"
out="$(PATH="$work/co-none:$base" bash "$repo/scripts/check-mint-tools.sh" "$fixture" 2>&1)"; st=$?
if [ "$st" -ne 0 ] && grep -q '  - just: not found on PATH' <<<"$out" && grep -q '>= 1.42.0' <<<"$out"; then ok "no just: refused, minimum named"; else bad "no just: expected refusal (got $st): $out"; fi
# 4b. The floor itself and anything newer pass. 1.49.3 and 1.42.0 guard against a string compare.
for v in justok justnew; do
    mkdir -p "$work/cg-$v"; cp "$work/good/yq" "$work/good/nickel" "$work/cg-$v/"
    out="$(check "$work/$v" "$work/cg-$v")"; st=$?
    if [ "$st" -eq 0 ]; then ok "$v: accepted"; else bad "$v: expected exit 0 (got $st): $out"; fi
done
# The floor is READ from the repo's own contract, not hard-coded in the check.
mkdir -p "$work/floor/build/just" "$work/floor/scripts"
cp "$repo/build/just/provision.just" "$work/floor/build/just/provision.just"
sed -i -E 's/^(# requires: just >= )[0-9.]+/\19.9.9/' "$work/floor/build/just/provision.just"
out="$(cd "$work/floor" && PATH="$work/justok:$work/good:$base" bash "$repo/scripts/check-mint-tools.sh" . 2>&1)"; st=$?
if [ "$st" -ne 0 ] && grep -q '>= 9.9.9' <<<"$out"; then ok "the minimum follows build/just/provision.just"; else bad "the minimum is not read from provision.just (got $st): $out"; fi

# 5. The real recipe, with neither tool, must stop with the tree untouched.
cd "$repo" || exit 1
mkdir -p "$work/realjustdir"; [ -z "$realjust" ] || ln -s "$realjust" "$work/realjustdir/just"
if [ ! -f build/templates/identity.deed.in ]; then
    echo "  NOT RUN  recipe control: this tree is a minted child, not a mintable template"
elif [ -z "$realjust" ]; then
    echo "  NOT RUN  recipe control: no just on PATH"
else
    before="$(git status --porcelain --untracked-files=all)"
    cfg="$work/cfg"; mkdir -p "$cfg"
    out="$(env -i PATH="$base:$work/realjustdir" HOME="$cfg" XDG_CONFIG_HOME="$cfg" RSR_NON_INTERACTIVE=1 \
        PROJECT_NAME="Mint Check" REPO=mint-check OWNER=example-owner \
        AUTHOR="Example Author" AUTHOR_EMAIL=author@example.org CONFIRM=y \
        timeout 120 just repo-init </dev/null 2>&1)"; st=$?
    after="$(git status --porcelain --untracked-files=all)"
    if [ "$st" -ne 0 ] && grep -q 'mint aborted before writing anything — missing tool' <<<"$out"; then
        ok "just repo-init without nickel/yq: refused by the preflight"
    else
        bad "just repo-init without nickel/yq: expected the preflight refusal (exit $st): $(tail -5 <<<"$out")"
    fi
    if [ "$before" = "$after" ]; then ok "just repo-init without nickel/yq: tree unchanged"; else bad "tree changed"; fi
fi

[ "$fails" -eq 0 ] && { echo "mint_tools_preflight_test: all controls hold"; exit 0; }
echo "mint_tools_preflight_test: $fails control(s) failed" >&2; exit 1
