#!/bin/sh
# SPDX-License-Identifier: MPL-2.0
#
# session-start.sh: say, at Claude Code session start, when commit signing needs
# attention. It changes nothing: no key, no file, no git setting.
#
# Rule: metadatastician/standards STANDING-RULES.adoc SR-011. Agents hold no
# owner key, and the cloud platform's own signer signs commits. Silence here is
# not proof: ask GitHub whether each pushed commit is verified.

set -eu

# Cloud sessions only: a workstation has the owner's own signing setup.
[ "${CLAUDE_CODE_REMOTE:-}" = "true" ] || exit 0

if [ -n "${CLAUDE_SIGNING_KEY:-}" ]; then
  echo "CLAUDE_SIGNING_KEY is set and is being ignored (standards SR-011)."
fi

if [ "$(git config --type=bool --get commit.gpgsign 2>/dev/null || true)" != "true" ]; then
  echo "!!! WARNING: git is not set to sign commits in this session (standards SR-011)."
fi
