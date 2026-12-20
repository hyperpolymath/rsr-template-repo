#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
set -euo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/.github/ISSUE_TEMPLATE"
registry="$work/.github/labels.json"
file="$work/.github/ISSUE_TEMPLATE/fixture.yml"
echo '{"labels":[{"name":"bug"},{"name":"proofs"}],"frozen":["dependencies"]}' > "$registry"

expect() {
  local want=$1 title=$2 needle=${3:-} rc=0
  bash "$repo/scripts/check-issue-template-labels.sh" "$work" > "$work/log" 2>&1 || rc=$?
  if [[ "$rc" != "$want" ]] || { [[ -n "$needle" ]] && ! grep -Fq -- "$needle" "$work/log"; }; then
    printf 'FAIL: %s (expected %s, got %s)\n' "$title" "$want" "$rc" >&2
    cat "$work/log" >&2
    exit 1
  fi
  printf 'PASS: %s\n' "$title"
}

printf 'labels: [bug, proofs]\n' > "$file"
expect 0 'inline array'
printf 'labels:\n  - bug\n  - proofs\n' > "$file"
expect 0 'block array'
printf 'labels: "bug, proofs"\n' > "$file"
expect 0 'comma-delimited scalar'
printf 'labels: []\n' > "$file"
expect 0 'explicit empty array'
printf 'body:\n  labels: [nested-only]\n' > "$file"
expect 0 'absent top-level declaration'
printf 'labels:\n  - bug\n  - ghost\n' > "$file"
expect 1 'unknown block-array label' '"ghost"'
printf 'labels: "bug, ghost"\n' > "$file"
expect 1 'unknown comma-delimited label' '"ghost"'
printf 'labels: [dependencies]\n' > "$file"
expect 1 'frozen alone does not provision a label' '"dependencies"'
printf 'labels: [bug]\nlabels: [proofs]\n' > "$file"
expect 2 'duplicate top-level labels key' 'Invalid issue-form labels'
printf 'labels: [42]\n' > "$file"
expect 2 'non-string label is rejected'
printf 'labels: "bug, "\n' > "$file"
expect 2 'empty comma element is rejected'
printf 'labels:\n' > "$file"
expect 2 'null labels are rejected'
printf 'labels: [bug\n' > "$file"
expect 2 'malformed YAML fails closed'
printf 'labels: [bug]\n---\nlabels: [ghost]\n' > "$file"
expect 2 'multiple YAML documents fail closed'
rm "$file"
printf 'contact_links: []\n' > "$work/.github/ISSUE_TEMPLATE/config.yml"
expect 2 'a chooser alone is not an issue form' 'No issue forms found'
printf 'labels: [bug]\n' > "$file"
echo '{"labels":[]}' > "$registry"
expect 2 'empty registry is not a valid provisioning inventory' 'Invalid label registry'
