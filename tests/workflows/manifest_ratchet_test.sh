#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# manifest_ratchet_test.sh — positive and negative controls for
# scripts/check-manifest-ratchet.sh, each in a throwaway git repository.
#
# Exit: 0 all controls hold; 1 a control failed.

set -uo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
CHECKS=0
FAILED=0
M=verification/proofs/idris2/MANIFEST
P=verification/proofs/idris2

# fixture: a repository whose first commit lists A (gated) and B (quarantine).
fixture() {
  d="$WORK/$((++CHECKS))"
  mkdir -p "$d/scripts" "$d/$P" "$d/src/abi"
  cp "$REPO_DIR/scripts/check-manifest-ratchet.sh" "$d/scripts/"
  echo 'module A' >"$d/src/abi/A.idr"
  echo 'module B' >"$d/src/abi/B.idr"
  printf '# note\nsrc/abi|A.idr|gated|\nsrc/abi/|B.idr|quarantine| broken\n' >"$d/$M"
  git -C "$d" init -q
  git -C "$d" add -A
  git -C "$d" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm base
}

# run WANT_RC LABEL [BASE]
run() {
  local want="$1" label="$2" base="${3-HEAD}" rc=0 out
  out="$(bash "$d/scripts/check-manifest-ratchet.sh" ${base:+"$base"} 2>&1)" || rc=$?
  if [[ "$rc" -eq "$want" ]]; then
    echo "  PASS  $label"
  else
    FAILED=$((FAILED + 1))
    echo "  FAIL  $label (want rc=$want, got rc=$rc)"
    printf '%s\n' "$out"
  fi
}

fixture; run 0 "an unchanged MANIFEST passes"
fixture; echo 'src/abi|C.idr|gated|' >>"$d/$M"; run 0 "a new entry passes"
fixture; sed -i 's/quarantine| broken/gated|/' "$d/$M"; run 0 "a promotion to gated passes"
fixture; : >"$d/$M"; run 1 "an emptied MANIFEST fails"
fixture; sed -i '/A[.]idr/d' "$d/$M"; run 1 "removing one gated line fails"
fixture; sed -i '/B[.]idr/d' "$d/$M"; run 1 "removing a quarantined line fails"
fixture; sed -i 's/^src/# src/' "$d/$M"; run 1 "commenting the lines out fails"
fixture; sed -i 's/A[.]idr|gated/A.idr|quarantine/' "$d/$M"; run 1 "demoting gated to quarantine fails"
fixture; rm "$d/$M"; run 1 "a deleted MANIFEST fails"
fixture; rm "$d/src/abi/A.idr"; sed -i '/A[.]idr/d' "$d/$M"; run 1 "deleting the proof with its line fails"
fixture; mv "$d/src/abi/A.idr" "$d/src/abi/Z.idr"; sed -i 's/A[.]idr/Z.idr/' "$d/$M"; run 0 "a moved proof passes"
fixture; rm "$d/src/abi/A.idr"; echo 'module Z' >"$d/src/abi/Z.idr"; sed -i 's/A[.]idr/Z.idr/' "$d/$M"; run 1 "a different file in its place fails"
fixture; cp "$d/src/abi/A.idr" "$d/src/abi/Z.idr"; sed -i 's/A[.]idr|gated/Z.idr|quarantine/' "$d/$M"; run 1 "a move into quarantine fails"
fixture; run 1 "an unreadable base fails" 0000000000000000000000000000000000000000
fixture; run 2 "no argument is a usage error" ""

echo "$CHECKS controls, $FAILED failed"
[[ "$FAILED" -eq 0 ]]
