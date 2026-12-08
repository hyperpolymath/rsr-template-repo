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
#        bash scripts/tooling-default.sh --into DEED [DIR]
#                                                write the clause into the (praxis-deed …) form of DEED, as its
#                                                last clause (repo-init does this at mint, after the prune). A DEED
#                                                that already declares (tooling …) is kept as it is: that is the
#                                                owner's declaration, and `quality` checks it.
# Exit:  0 for a readable DIR (an empty tree prints nothing and writes nothing); 2 usage error;
#        3 DEED cannot take the clause (nothing is written).
set -uo pipefail

usage() { echo "usage: tooling-default.sh [--uncovered | --into DEED] [DIR]" >&2; exit 2; }
uncovered=0
into=""
if [[ "${1:-}" == --uncovered ]]; then uncovered=1; shift
elif [[ "${1:-}" == --into ]]; then
    [[ -n "${2:-}" ]] || usage
    into="$2"; shift 2
fi
dir="${1:-.}"
[[ -d "$dir" ]] || usage
# DEED is named relative to the caller's directory: resolve it before moving to DIR.
if [[ -n "$into" ]]; then
    [[ -f "$into" ]] || { echo "tooling-default: $into is not a file" >&2; exit 2; }
    into="$(cd "$(dirname "$into")" && pwd)/$(basename "$into")"
fi
cd "$dir" || exit 2

# Where the template ships scripts. Anything else is the repository's own business to declare.
shell_globs=(
    "launcher.sh" "scripts/**/*.sh" "tests/**/*.sh" ".github/hooks/**/*.sh" ".github/actions/**/*.sh"
    "build/just/**/*.sh" "build/container/**/*.sh" ".machine_readable/scripts/**/*.sh"
    ".machine_readable/coaptation/**/*.sh" ".machine_readable/arrival-pack/**/*.sh" "www/tests/**/*.sh"
    # Scripts the template ships outside the directories above. Each is tooling, not product:
    #   .claude/hooks/   the agent session hook             benches/    the template's bench harness
    #   features/        feature bootstrap scripts (ssg)     session/    the session dispatch + local hooks
    #   archetypes/      overlay scripts, present in a template tree only (a mint removes archetypes/;
    #                    a path matching no file is left out of the clause, so it never goes stale)
    ".claude/hooks/**/*.sh" "benches/**/*.sh" "features/**/*.sh" "session/**/*.sh" "archetypes/**/*.sh"
)
js_globs=(
    "scripts/**/*.js" "scripts/**/*.mjs" "scripts/**/*.cjs" "tests/**/*.js" "tests/**/*.mjs" "tests/**/*.cjs"
    "www/tests/**/*.js" "www/tests/**/*.mjs" "www/tests/**/*.cjs"
)

# matches GLOB — repo-relative regular files (not links, not vendored dirs) matching GLOB.
# compgen -G expands the pattern itself (globstar on, no dotglob: shell semantics, as in plasma's
# rule), so the pattern is never word-split by this script.
matches() {
    ( shopt -s globstar nullglob
      while IFS= read -r f; do
          [[ -f "$f" && ! -L "$f" ]] || continue
          case "/$f/" in */.git/*|*/node_modules/*|*/target/*|*/vendor/*|*/third_party/*) continue ;; esac
          printf '%s\n' "$f"
      done < <(compgen -G "$1" || true) | sort )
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

clause=""
if [[ -n "$sets" ]]; then
    clause="  (tooling"$'\n'"${sets%$'\n'})"
fi

if [[ -z "$into" ]]; then
    [[ -z "$clause" ]] || printf '%s\n' "$clause"
    exit 0
fi

# --into: nothing to declare, or already declared, writes nothing.
if [[ -z "$clause" ]]; then echo "tooling: no scripts to declare; $into unchanged"; exit 0; fi
if grep -Eq '^[[:space:]]*\(tooling([[:space:]]|$)' "$into"; then
    echo "tooling: $into already declares (tooling …); kept as it is"; exit 0
fi
# The clause goes last inside the (praxis-deed …) form: strip the final ")" of the last
# non-comment line and close the form after the clause. Anything else (a trailing comment on
# that line, no closing paren) is refused: nothing is written, and the mint stops.
last="$(grep -nvE '^[[:space:]]*(;|$)' "$into" | tail -n1 | cut -d: -f1)"
[[ -n "$last" ]] || { echo "tooling-default: $into holds no deed form" >&2; exit 3; }
line="$(sed -n "${last}p" "$into")"
if ! [[ "$line" =~ \)[[:space:]]*$ ]]; then
    echo "tooling-default: the last line of $into does not end with the form's closing ')': $line" >&2; exit 3
fi
tmp="$(mktemp)" || exit 2
{
    head -n "$((last - 1))" "$into"
    printf '%s\n' "$(printf '%s' "$line" | sed -E 's/\)[[:space:]]*$//')"
    printf '%s)\n' "$clause"
    tail -n "+$((last + 1))" "$into"
} > "$tmp" && cat "$tmp" > "$into"
rm -f -- "$tmp"
echo "tooling: declared (tooling …) in $into"
