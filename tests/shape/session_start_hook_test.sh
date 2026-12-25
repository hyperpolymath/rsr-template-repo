#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# Contract test for .claude/hooks/session-start.sh (standards SR-011): it ignores
# CLAUDE_SIGNING_KEY without printing it, changes nothing, and warns only when
# git is not set to sign. Uses a made-up value and a throwaway HOME.
#
# SCRIPT=<path> runs it against another copy of the hook.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="${SCRIPT:-$ROOT/.claude/hooks/session-start.sh}"
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
FAKE="bWFkZS11cC12YWx1ZQ=="
IGNORED="CLAUDE_SIGNING_KEY is set and is being ignored (standards SR-011)."
UNSIGNED="!!! WARNING: git is not set to sign commits in this session (standards SR-011)."
fail=0

# case_is NAME SIGNING(true|false) WANT [VAR=VALUE...]: exact output, exit 0, HOME untouched.
case_is() {
  local name="$1" signing="$2" want="$3" got rc=0 before
  shift 3
  rm -rf "${T:?}/home"; mkdir "$T/home"
  printf '[commit]\n\tgpgsign = %s\n' "$signing" > "$T/home/.gitconfig"
  before="$(cat "$T/home/.gitconfig")"
  got="$(cd "$T" && env -i PATH="$PATH" HOME="$T/home" GIT_CONFIG_NOSYSTEM=1 "$@" sh "$SCRIPT" 2>&1)" || rc=$?
  if [ "$rc" = 0 ] && [ "$got" = "$want" ] && [ "$(cat "$T/home/.gitconfig")" = "$before" ] \
    && [ "$(ls -A "$T/home")" = .gitconfig ]; then echo "  PASS: $name"
  else echo "  FAIL: $name (exit $rc, output '$got', HOME changed or output differs)"; fail=1; fi
}

KEY=(CLAUDE_SIGNING_KEY="$FAKE" CLAUDE_SIGNING_NAME=x CLAUDE_SIGNING_EMAIL=x@example.invalid)
case_is "platform signs, no key: silent" true "" CLAUDE_CODE_REMOTE=true
case_is "platform signs, key set: one line" true "$IGNORED" CLAUDE_CODE_REMOTE=true "${KEY[@]}"
case_is "nothing signs, no key: warns" false "$UNSIGNED" CLAUDE_CODE_REMOTE=true
case_is "nothing signs, key set: both lines" false "$IGNORED"$'\n'"$UNSIGNED" CLAUDE_CODE_REMOTE=true "${KEY[@]}"
case_is "not a cloud session: silent" false "" "${KEY[@]}"
exit "$fail"
