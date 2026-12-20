#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Static contract only: GitHub must separately provision these labels.
# Usage: check-issue-template-labels.sh [repo-root]
# 0 = checked and clean; 1 = form refers to unknown label(s);
# 2 = no check possible or invalid declaration.
set -euo pipefail
cd "${1:-.}" || exit 2
for exe in jq yq; do
  command -v "$exe" >/dev/null || { printf 'Required tool missing: %s\n' "$exe" >&2; exit 2; }
done
yq --version | grep -Fq mikefarah || { echo 'Mike Farah yq is required' >&2; exit 2; }

registry=.github/labels.json
if ! jq -es '
  length == 1 and (.[0].labels | type == "array" and length > 0
    and all(.[]; (.name | type == "string" and length > 0))
    and (map(.name) | length == (unique | length)))' "$registry" >/dev/null; then
  printf 'Invalid label registry: %s\n' "$registry" >&2
  exit 2
fi

shopt -s nullglob
checked=0
result=0
for file in .github/ISSUE_TEMPLATE/*.yml .github/ISSUE_TEMPLATE/*.yaml; do
  case "$file" in */config.yml|*/config.yaml) continue ;; esac
  checked=$((checked + 1))
  # Preserve the occurrences of the top-level key so duplicate declarations
  # cannot silently turn into a last-one-wins JSON object.
  if ! labels=$(yq -p yaml -o json -I 0 '[tag, (to_entries | map(select(.key == "labels") | .value))]' "$file" |
      jq -sc '
        def trim: gsub("^[[:space:]]+|[[:space:]]+$"; "");
        if length != 1 or .[0][0] != "!!map" then error("expected one YAML mapping")
        else .[0][1] end
        | if length == 0 then []
          elif length != 1 then error("duplicate labels key")
          else .[0] | if type == "string" then split(",") | map(trim)
                      elif type == "array" then .
                      else error("labels must be an array or a comma-delimited string")
                      end
          end
        | if all(.[]; type == "string" and length > 0) then .
          else error("invalid label name") end'); then
    printf 'Invalid issue-form labels in %s\n' "$file" >&2
    result=2
    continue
  fi
  if ! unknown=$(jq -r --argjson names "$labels" '
      [.labels[].name] as $allowed
      | $names | unique[] | select(. as $n | $allowed | index($n) | not)
      | @json' "$registry"); then
    printf 'Could not compare labels in %s\n' "$file" >&2
    result=2
    continue
  fi
  if [[ -n "$unknown" ]]; then
    while IFS= read -r name; do
      printf '%s: label not provisioned by registry: %s\n' "$file" "$name" >&2
    done <<< "$unknown"
    if [[ "$result" == 0 ]]; then result=1; fi
  fi
done
if [[ "$checked" == 0 ]]; then
  echo 'No issue forms found; no label assertions checked' >&2
  exit 2
fi
printf 'Compared %s issue forms with %s\n' "$checked" "$registry"
exit "$result"
