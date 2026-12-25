#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# container_image_name_test.sh — controls for scripts/image-name.sh, the one
# definition of the image / default service name rule, and for its two callers:
# build/just/container.just (`image`, which the recipes tag, push and run) and
# build/just/repo-init.just (the default service name).
#
# The recipes once used the project name as written. An image reference is lower
# case, so a repo whose name has capitals (any Julia package:
# CoprocessorRuntime.jl) got an invalid one. The rule is lower case, with "."
# and "_" mapped to "-". `just --dry-run` prints each recipe as it would run,
# with nothing run.
#
# Needs just when the container module is present. Exit: 0 all controls hold
# (or neither the module nor the script is here); 1 otherwise.

set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$REPO_DIR" || exit 1
SCRIPT=scripts/image-name.sh
MODULE=build/just/container.just
MINT=build/just/repo-init.just

if [[ ! -f "$SCRIPT" ]]; then
    if [[ ! -f "$MODULE" ]]; then
        echo "SKIP: no $MODULE and no $SCRIPT"
        exit 0
    fi
    echo "FAIL: $MODULE is present but $SCRIPT is missing" >&2
    exit 1
fi

TMP="$(mktemp -d)" || { echo "FAIL: mktemp" >&2; exit 1; }
trap 'rm -rf "$TMP"' EXIT

FAILED=0
CHECKS=0
# equal LABEL GOT WANT
equal() {
    CHECKS=$((CHECKS + 1))
    if [[ "$2" == "$3" ]]; then echo "  PASS  $1"; else FAILED=$((FAILED + 1)); echo "  FAIL  $1"; echo "        want: $3"; echo "        got:  $2"; fi
}

# ── The rule itself ────────────────────────────────────────────────────────
name_of() { bash "$SCRIPT" "$@" 2>&1; }
equal "a lower-case slug is unchanged"          "$(name_of my-project)"            "my-project"
equal "capitals are lowered, the dot becomes -" "$(name_of CoprocessorRuntime.jl)" "coprocessorruntime-jl"
equal "underscores become -"                    "$(name_of My_Repo.Thing)"         "my-repo-thing"
# shellcheck disable=SC2016  # the command substitution is a literal on purpose
equal "a command substitution in a name is data" "$(name_of '$(printf X)Foo')" '$(printf x)foo'
equal "an empty name prints an empty line"      "$(name_of '' | wc -l | tr -d ' ')$(name_of '')" "1"
# usage LABEL ARGS... -> exit 2, nothing on stdout, usage on stderr
usage() {
    local label="$1" out rc; shift
    out="$(bash "$SCRIPT" "$@" 2>"$TMP/err")"; rc=$?
    equal "$label is a usage error" "$rc:$out:$(grep -c '^usage: image-name.sh NAME' "$TMP/err")" "2::1"
}
usage "no argument"
usage "two arguments" one two

# ── Neither caller keeps its own copy of the rule ──────────────────────────
# own_copy FILE -> prints the lines that derive the name in place: just's
# replace_regex over lowercase, bash's "." and "_" mapping, or any assignment of
# `image` or DEFAULT_SERVICE_NAME that does not call the script.
own_copy() {
    grep -nE 'replace_regex\([[:space:]]*lowercase|//\[[._]+\]/-' "$1"
    grep -nE '^image[[:space:]]*:=|^[[:space:]]*DEFAULT_SERVICE_NAME=' "$1" | grep -vF 'image-name.sh'
}
flagged() { if [[ -n "$(own_copy "$1")" ]]; then echo yes; else echo no; fi; }

printf '%s\n' "image := replace_regex(lowercase(project), '[._]', '-')" > "$TMP/copy.just"
# shellcheck disable=SC2016  # planted shell text, never run
printf '%s\n' '    DEFAULT_SERVICE_NAME="$_repo_lc"' '    DEFAULT_SERVICE_NAME="${DEFAULT_SERVICE_NAME//[._]/-}"' > "$TMP/copy.sh"
# shellcheck disable=SC2016
printf '%s\n' "image := shell('bash \"\$1\" \"\$2\"', 'scripts/image-name.sh', project)" \
    '    DEFAULT_SERVICE_NAME="$(bash scripts/image-name.sh "$REPO")"' > "$TMP/clean"
equal "control: a planted just copy is flagged"  "$(flagged "$TMP/copy.just")" "yes"
equal "control: a planted bash copy is flagged"  "$(flagged "$TMP/copy.sh")"   "yes"
equal "control: a call to the script passes"     "$(flagged "$TMP/clean")"     "no"

# caller FILE ASSIGNMENT_REGEX — FILE has no copy and its assignment calls the script.
caller() {
    [[ -f "$1" ]] || return 0
    equal "$1 carries no copy of the rule" "$(own_copy "$1")" ""
    equal "$1 calls $SCRIPT" "$(grep -E "$2" "$1" | grep -cF "$SCRIPT")" "1"
}
caller "$MODULE" '^image[[:space:]]*:='
caller "$MINT" '^[[:space:]]*DEFAULT_SERVICE_NAME='

# ── What the container recipes would run ───────────────────────────────────
if [[ -f "$MODULE" ]]; then
    command -v just >/dev/null 2>&1 || { echo "FAIL: just is required" >&2; exit 1; }
    # refs NAME RECIPE -> every image operand tagged latest that the recipe prints,
    # whole, one per line: a `:latest-debug` operand comes out as itself and fails
    # the comparison. `--dry-run` prints every branch of a recipe, so this reads the
    # plain-engine branches; it does not show which branch a tree would take.
    refs() { just --set project "$1" --dry-run "$2" 2>&1 | grep -oE '[^ ]+:latest[^ ]*' | sort -u; }

    # The extraction keeps the whole operand, so a longer tag cannot pass as latest.
    equal "a :latest-debug operand is read whole" \
        "$(grep -oE '[^ ]+:latest[^ ]*' <<<'engine push coprocessorruntime-jl:latest-debug')" "coprocessorruntime-jl:latest-debug"

    for recipe in container-build container-push container-run; do
        equal "$recipe uses a valid reference for CoprocessorRuntime.jl" \
            "$(refs CoprocessorRuntime.jl "$recipe")" "coprocessorruntime-jl:latest"
    done
    equal "container-push maps underscores too" "$(refs My_Repo.Thing container-push)" "my-repo-thing:latest"
else
    echo "  SKIP  recipe controls: no $MODULE (containerisation was removed from this repo)"
fi

echo "$CHECKS controls, $FAILED failed"
[[ "$FAILED" -eq 0 ]]
