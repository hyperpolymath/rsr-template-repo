#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# tooling-default.sh — print the default (tooling …) clause for the scripts this repository
# ships, ready to sit in .machine_readable/descriptiles/provisioning_praxis.deed.
#
# Shell is tooling, not product (owner ruling 2026-12-07): the scripts a repository carries to
# build, test and check itself are DECLARED, and `just quality` runs a checker on every one
# (scripts/quality-policy.sh). A declaration naming a path that matches nothing is stale and
# fails that gate, so this emits only the paths that match at least one regular file NOW, and
# only the sets that keep any path. Run it after the tree has been pruned (at mint), never before.
#
# Usage: bash scripts/tooling-default.sh [DIR]   print the clause for DIR (default: .)
#        bash scripts/tooling-default.sh --uncovered [DIR]
#                                                list *.sh/*.js/*.mjs/*.cjs files the clause does NOT cover
# Exit:  0 always for a readable DIR (an empty tree prints nothing); 2 usage error
set -uo pipefail

uncovered=0
if [[ "${1:-}" == --uncovered ]]; then uncovered=1; shift; fi
dir="${1:-.}"
[[ -d "$dir" ]] || { echo "usage: tooling-default.sh [--uncovered] [DIR]" >&2; exit 2; }
cd "$dir" || exit 2

# Where the template ships scripts. Anything else is the repository's own business to declare.
shell_globs=(
    "launcher.sh" "scripts/**/*.sh" "tests/**/*.sh" ".github/hooks/**/*.sh" ".github/actions/**/*.sh"
    "build/just/**/*.sh" "build/container/**/*.sh" ".machine_readable/scripts/**/*.sh"
    ".machine_readable/coaptation/**/*.sh" ".machine_readable/arrival-pack/**/*.sh" "www/tests/**/*.sh"
)
js_globs=(
    "scripts/**/*.js" "scripts/**/*.mjs" "scripts/**/*.cjs" "tests/**/*.js" "tests/**/*.mjs" "tests/**/*.cjs"
    "www/tests/**/*.js" "www/tests/**/*.mjs" "www/tests/**/*.cjs"
)

# matches GLOB — repo-relative regular files (not links, not vendored dirs) matching GLOB.
matches() {
    ( shopt -s globstar nullglob dotglob; IFS=$'\n'
      # shellcheck disable=SC2086  # the glob is meant to expand here
      for f in $1; do
          [[ -f "$f" && ! -L "$f" ]] || continue
          case "/$f/" in */.git/*|*/node_modules/*|*/target/*|*/vendor/*|*/third_party/*) continue ;; esac
          printf '%s\n' "$f"
      done )
}

covered=""
sets=""
emit_set() { # CHECK GLOB...
    local chk="$1" g kept=() files
    shift
    for g in "$@"; do
        files="$(matches "$g")"
        [[ -n "$files" ]] || continue
        kept+=("\"$g\"")
        covered+="$files"$'\n'
    done
    [[ ${#kept[@]} -gt 0 ]] || return 0
    sets+="    (set :paths (${kept[*]}) :check \"$chk\")"$'\n'
}
emit_set shell "${shell_globs[@]}"
emit_set js "${js_globs[@]}"

if [[ "$uncovered" -eq 1 ]]; then
    covered="$(printf '%s' "$covered" | sed '/^$/d' | sort -u)"
    all="$(find . \( -name .git -o -name node_modules -o -name target -o -name vendor -o -name third_party \) -prune -o -type f \
        \( -name '*.sh' -o -name '*.js' -o -name '*.mjs' -o -name '*.cjs' \) -print | sed 's#^\./##' | sort -u)"
    if [[ -n "$covered" ]]; then comm -23 <(printf '%s\n' "$all") <(printf '%s\n' "$covered"); else printf '%s\n' "$all"; fi
    exit 0
fi

if [[ -n "$sets" ]]; then
    printf '  (tooling\n'
    printf '%s' "${sets%$'\n'}"
    printf ')\n'
fi
