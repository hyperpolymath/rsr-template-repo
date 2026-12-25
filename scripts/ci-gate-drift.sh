#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# ci-gate-drift.sh — the one helper for the repo's required-check list.
#
# A repository's CI-gate required-check list lives in TWO places (owner ruling
# 2026-12-01, "Mint emits both"): the suite profile
# profiles/ci-gate/<owner>/<repo>.json in hyperpolymath/proven-cicd-and-workflows
# (read by the suite's reusable ci-gate.yml at the commit pinned in
# .github/workflows/ci-gate.yml), and the `(ci-gate …)` clause of the repo deed.
# Spec: metadatastician/standards 1-formats/deed/spec/CI-GATE-CLAUSE-SPEC.adoc.
# Prose for this repository: .github/workflows/README.adoc, "Mint emission and drift (stage 1)".
#
# Usage:
#   ci-gate-drift.sh [check]       fail unless the deed clause equals the suite
#                                  profile at the pinned commit (stage 1 drift gate)
#   ci-gate-drift.sh pin           print the suite commit pinned in ci-gate.yml
#   ci-gate-drift.sh emit --out FILE
#                                  write the profile derived from the deed's clause
#                                  to FILE (JCS, via deed_lint.js --ci-gate-profile),
#                                  validate it, and print the submission steps. The
#                                  mint (build/just/repo-init.just) calls this and
#                                  nothing else: there is one emitter.
#
# Every failure is a refusal (fail closed): an unfetchable or missing profile
# (404), a deed with no (ci-gate …) clause, two different pins, a pin that is
# not a full 40-hex commit, a checksum mismatch, a missing tool, or any
# difference between the two lists.
#
# deed_lint.js is fetched from metadatastician/standards at a pinned commit and
# verified by SHA-256, as estate-rules.yml fetches kyaml-format.sh. THE PIN
# BELOW IS A COMMIT OF AN UNMERGED STANDARDS PULL REQUEST (branch
# claude/serene-babbage-mgd8d7, the commit that added the (ci-gate …) modes of
# deed_lint.js). Bump LINT_SHA and LINT_SHA256 to the merge commit once that
# pull request lands, so the pin does not rest on a branch that can be deleted.
#
# Environment (all optional; the overrides exist so tests need no network):
#   CI_GATE_ROOT          repository root (default: the parent of scripts/)
#   CI_GATE_WORKFLOW      the ci-gate caller (default: ROOT/.github/workflows/ci-gate.yml)
#   CI_GATE_DEED          the repo deed (default: the one *_chora.deed at ROOT)
#   CI_GATE_REPOSITORY    OWNER/REPO (default: GITHUB_REPOSITORY, else the git remote)
#   CI_GATE_PROFILE_FILE  a local profile to compare instead of fetching it
#   CI_GATE_DEED_LINT     a local deed_lint.js to run instead of fetching the pinned one
#
# Exit: 0 ok; 1 drift or any refusal; 2 usage error or a missing tool or input.
set -euo pipefail

# The suite that holds the profiles and the reusable gate.
SUITE_REPO="hyperpolymath/proven-cicd-and-workflows"
SUITE_RAW="https://raw.githubusercontent.com/${SUITE_REPO}"

# deed_lint.js, pinned (see the note above: unmerged standards commit).
LINT_RAW="https://raw.githubusercontent.com/metadatastician/standards"
LINT_SHA="d50d391cc093d4f16b2d3e533de87268cf6bd2d6"
LINT_PATH="1-formats/deed/tools/deed_lint.js"
LINT_SHA256="503f5348c008f813bfae7ab868f7cb6a60bd9fbed3e0a7ba6fd092cdb53c07b1"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${CI_GATE_ROOT:-$(cd "$HERE/.." && pwd)}"
WORKFLOW="${CI_GATE_WORKFLOW:-$ROOT/.github/workflows/ci-gate.yml}"

TMP=""
cleanup() { [ -z "$TMP" ] || rm -rf "$TMP"; }
trap cleanup EXIT

die()   { echo "ci-gate-drift: $1" >&2; exit "${2:-1}"; }
usage() { sed -n '15,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2; exit 2; }
need()  { command -v "$1" >/dev/null 2>&1 || die "$1 is required but is not on PATH" 2; }
tmpdir() { [ -n "$TMP" ] || TMP="$(mktemp -d)"; }

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
  else die "sha256sum or shasum is required to verify deed_lint.js" 2; fi
}

# fetch URL OUT — https only, no redirect to another scheme, any HTTP error fatal.
fetch() {
  need curl
  curl --proto '=https' --proto-redir '=https' --fail --silent --show-error \
    --location --retry 2 --max-time 60 --output "$2" "$1" \
    || die "cannot fetch $1 (a 404 here means the suite has no such file at that commit)"
}

# suite_pin — the one commit the gate and gate-pr jobs name for the suite's
# reusable ci-gate.yml. Prints it; refuses unless both jobs name the same full
# 40-hex SHA (a tag, a branch or an abbreviation is not a pin).
suite_pin() {
  [ -f "$WORKFLOW" ] || die "no ci-gate caller at $WORKFLOW" 2
  local pairs
  # "job<TAB>ref" for every uncommented `uses:` of the suite's reusable.
  pairs="$(awk -v suite="$SUITE_REPO" '
    /^jobs:[[:space:]]*(#.*)?$/ { injobs = 1; next }
    injobs && /^  [A-Za-z0-9_-]+:[[:space:]]*(#.*)?$/ { job = $1; sub(/:$/, "", job); next }
    injobs && job != "" && /^[[:space:]]+uses:/ {
      line = $0
      sub(/^[[:space:]]+uses:[[:space:]]*/, "", line)
      gsub(/["\047]/, "", line)
      want = suite "/.github/workflows/ci-gate.yml@"
      if (index(line, want) == 1) {
        ref = substr(line, length(want) + 1)
        sub(/[[:space:]].*$/, "", ref)
        printf "%s\t%s\n", job, ref
      }
    }' "$WORKFLOW")"
  [ -n "$pairs" ] || die "$WORKFLOW calls no ${SUITE_REPO} ci-gate.yml reusable"
  local jobs="" ref="" first="" job
  while IFS="$(printf '\t')" read -r job ref; do
    [[ "$ref" =~ ^[0-9a-f]{40}$ ]] \
      || die "job '$job' pins the suite at '$ref', which is not a full 40-hex commit SHA"
    if [ -z "$first" ]; then first="$ref"
    elif [ "$ref" != "$first" ]; then
      die "the ci-gate jobs pin different suite commits ($first and $ref in job '$job'); gate and gate-pr must name the same one"
    fi
    jobs="$jobs $job "
  done <<EOF
$pairs
EOF
  case "$jobs" in *" gate "*) ;; *) die "no job 'gate' calls the suite's ci-gate.yml in $WORKFLOW" ;; esac
  case "$jobs" in *" gate-pr "*) ;; *) die "no job 'gate-pr' calls the suite's ci-gate.yml in $WORKFLOW" ;; esac
  printf '%s\n' "$first"
}

# repo_slug — OWNER/REPO of this checkout.
repo_slug() {
  local slug="${CI_GATE_REPOSITORY:-}" o n
  if [ -z "$slug" ]; then
    n="$(bash "$HERE/repo-slug.sh" --name "$ROOT")" || die "cannot tell which repository this is" 2
    o="$(bash "$HERE/repo-slug.sh" --owner "$ROOT")" \
      || die "cannot tell the repository owner (set GITHUB_REPOSITORY or CI_GATE_REPOSITORY to OWNER/REPO)" 2
    slug="$o/$n"
  fi
  if [[ "$slug" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] && [[ "$slug" != *..* ]]; then
      :
  else
      die "'$slug' is not an OWNER/REPO repository name" 2
  fi
  printf '%s\n' "$slug"
}

# find_deed — the repo deed.
find_deed() {
  local d="${CI_GATE_DEED:-}"
  [ -n "$d" ] || d="$(bash "$HERE/deed-field.sh" --find "$ROOT")" || die "no single *_chora.deed at $ROOT" 2
  [ -r "$d" ] || die "cannot read the deed $d" 2
  printf '%s\n' "$d"
}

# lint_path — path of a deed_lint.js to run: the override, or the pinned file
# fetched and checked against LINT_SHA256 (a mismatch is fatal).
lint_path() {
  if [ -n "${CI_GATE_DEED_LINT:-}" ]; then
    [ -r "$CI_GATE_DEED_LINT" ] || die "CI_GATE_DEED_LINT is not a readable file: $CI_GATE_DEED_LINT" 2
    printf '%s\n' "$CI_GATE_DEED_LINT"; return 0
  fi
  tmpdir
  fetch "$LINT_RAW/$LINT_SHA/$LINT_PATH" "$TMP/deed_lint.js"
  local got; got="$(sha256_of "$TMP/deed_lint.js")"
  [ "$got" = "$LINT_SHA256" ] \
    || die "deed_lint.js at $LINT_SHA has sha256 $got, expected $LINT_SHA256; refusing to run it"
  printf '%s\n' "$TMP/deed_lint.js"
}

cmd_check() {
  need bun
  tmpdir
  local pin slug deed profile lint
  pin="$(suite_pin)"
  slug="$(repo_slug)"
  deed="$(find_deed)"
  if [ -n "${CI_GATE_PROFILE_FILE:-}" ]; then
    [ -r "$CI_GATE_PROFILE_FILE" ] || die "CI_GATE_PROFILE_FILE is not a readable file: $CI_GATE_PROFILE_FILE" 2
    profile="$CI_GATE_PROFILE_FILE"
  else
    tmpdir
    profile="$TMP/profile.json"
    fetch "$SUITE_RAW/$pin/profiles/ci-gate/$slug.json" "$profile"
  fi
  lint="$(lint_path)"
  echo "ci-gate-drift: $slug, suite pin $pin, deed $(basename "$deed"), profile ${CI_GATE_PROFILE_FILE:-profiles/ci-gate/$slug.json}"
  if bun "$lint" --ci-gate-drift "$deed" "$profile" "$slug"; then
    return 0
  fi
  die "the deed's (ci-gate …) clause and the suite profile differ (or one is invalid): see above"
}

# validate_profile FILE OWNER/REPO — jq structural check of an emitted profile
# (the suite's own validator, scripts/validate-ci-gate-profile.sh, is run by the
# owner on the submission) plus the JCS form: compact, sorted, one final newline.
validate_profile() {
  need jq
  jq -e --arg repo "$2" '
    type == "object"
    and ((keys | sort) == ["checks", "repository", "schema_version"])
    and .schema_version == 2
    and .repository == $repo
    and (.checks | type == "array" and length > 0)
    and (.checks | all(.[];
          type == "object"
          and ((keys | sort) == ["job", "workflow"])
          and (.job | type == "string" and length > 0)
          and (.workflow | type == "string" and test("^\\.github/workflows/[A-Za-z0-9._-]+\\.ya?ml$"))))
    and ((.checks | map([.workflow, .job])) as $k | $k == ($k | sort) and $k == ($k | unique))
  ' "$1" >/dev/null || die "the emitted profile $1 is not a valid ci-gate profile for $2"
  jq -cS . "$1" | cmp -s - "$1" || die "the emitted profile $1 is not in JCS form (compact, sorted, one final newline)"
}

cmd_emit() {
  local out=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --out) [ $# -ge 2 ] || usage; out="$2"; shift 2 ;;
      *) usage ;;
    esac
  done
  [ -n "$out" ] || usage
  need bun
  tmpdir
  local slug deed lint n
  slug="$(repo_slug)"
  deed="$(find_deed)"
  lint="$(lint_path)"
  # The deed must carry a valid clause (an absent clause is an error here).
  bun "$lint" --ci-gate "$deed" >/dev/null \
    || die "$(basename "$deed") has no valid (ci-gate …) clause; the mint copies the template's, so this deed lost it"
  bun "$lint" --ci-gate-profile "$deed" "$slug" > "$TMP/emitted.json" \
    || die "deed_lint.js --ci-gate-profile failed for $(basename "$deed")"
  validate_profile "$TMP/emitted.json" "$slug"
  mkdir -p "$(dirname "$out")"
  cp "$TMP/emitted.json" "$out"
  n="$(jq '.checks | length' "$out")"
  print_steps "$out" "$slug" "$n"
}

# print_steps FILE OWNER/REPO COUNT — the owner's submission steps. Scaffoldia
# prints the same text from the same call, so there is one wording.
print_steps() {
  local file="$1" slug="$2" n="$3" owner repo abs
  owner="${slug%%/*}"; repo="${slug##*/}"
  abs="$(cd "$(dirname "$file")" && pwd)/$(basename "$file")"
  cat <<EOF
  ci-gate:    wrote $file ($n checks, from the deed's (ci-gate …) clause)
              It is untracked and gitignored: the committed copy belongs to the suite.
              UNTIL the suite carries profiles/ci-gate/$owner/$repo.json at the commit
              pinned in .github/workflows/ci-gate.yml, CI / gate FAILS CLOSED and
              \`just ci-gate-drift\` fails. Submit the profile (owner action):
                git clone https://github.com/$SUITE_REPO
                cd ${SUITE_REPO##*/} && git switch -c ci-gate/$owner-$repo
                mkdir -p profiles/ci-gate/$owner && cp $abs profiles/ci-gate/$owner/$repo.json
                bash scripts/validate-ci-gate-profile.sh profiles/ci-gate/$owner/$repo.json $owner/$repo
                (commit, push, open a pull request)
              After it merges, bump the pin in $repo/.github/workflows/ci-gate.yml (both
              jobs, gate and gate-pr) to the merge commit; that is a gate file, so the
              tamper guard needs the owner's approval. Then run: just ci-gate-drift
EOF
}

mode="${1:-check}"
[ $# -eq 0 ] || shift
case "$mode" in
  check) [ $# -eq 0 ] || usage; cmd_check ;;
  pin)   [ $# -eq 0 ] || usage; suite_pin ;;
  emit)  cmd_emit "$@" ;;
  -h|--help|help) usage ;;
  *) usage ;;
esac
