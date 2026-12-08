#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# standards_owner_test.sh — every place the template names the estate canon's owner agrees with the ONE
# source, .machine_readable/standards-repo.txt (scripts/standards-repo.sh prints it).
#
# The canon moved from hyperpolymath/standards to metadatastician/standards. A workflow `uses:` of the old
# owner now starts no jobs, and a minted repo that repoints its calls and actions.lock must still pass the
# estate's own tests. A `uses:` / `repository:` line cannot read a file, so those stay literals; this test is
# what makes the single source binding: it fails when
#   1. a `uses: OWNER/standards…` or `repository: OWNER/standards` in .github/workflows names any owner but
#      the canonical one (the former owner is reported as moved, anything else as forged);
#   2. a script, test, build file or doc spells a github.com / raw.githubusercontent.com / api repos URL of
#      another owner's `standards`;
#   3. the former `hyperpolymath/standards` appears anywhere outside the list of places where it is history
#      or data (below), each with its reason.
# The owner is never derived from what is being checked. Controls run the same scan over planted trees: a
# forged workflow, the former owner, a forged URL, and a clean tree.
#
# Usage: bash tests/workflows/standards_owner_test.sh [REPO_ROOT]     Exit: 0 all hold | 1 a check failed
set -uo pipefail
REPO="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
fails=0; n=0
ok()  { n=$((n+1)); printf '  PASS  %s\n' "$1"; }
bad() { n=$((n+1)); fails=$((fails+1)); printf '  FAIL  %s\n' "$1" >&2; }
WORK="$(mktemp -d)"; trap 'case "$WORK" in /*) [[ -d "$WORK" ]] && rm -rf -- "$WORK" ;; esac' EXIT

SLUG="$(bash "$REPO/scripts/standards-repo.sh" "$REPO")" || { echo "FAIL: the standards owner source is missing or malformed" >&2; exit 1; }
OWNER="${SLUG%%/*}"; NAME="${SLUG##*/}"
FORMER=hyperpolymath

# Where the former owner's name may still appear, and why. Each is history or data, not a call:
#   CHANGELOG.adoc                                         dated history (issue references on the old owner)
#   docs/governance/TEMPLATE-LINEAGE-AUDIT.adoc            a dated audit of the template as it was
#   .machine_readable/template-capability-gates.toml       text mirrored from canon: fixed in standards, then synced
#   tests/workflows/canon_pin_check_test.sh                a fixture value for :proposed-by
#   tests/workflows/uuid_v8_test.sh                        the old birth path, an INPUT to a UUID derivation: it must not change
#   tests/workflows/standards_owner_test.sh                this test
#   tests/workflows/governance_policy_test.sh              names the move in a comment (and tests the former owner with a constant)
#   .machine_readable/standards-repo.txt                   the source itself records the move in its header
#   scripts/canon-pin-check.sh                             :proposed-by on the former owner is accepted on purpose (historical pins), see the comment there
FORMER_OK='^(CHANGELOG\.adoc|docs/governance/TEMPLATE-LINEAGE-AUDIT\.adoc|\.machine_readable/template-capability-gates\.toml|tests/workflows/canon_pin_check_test\.sh|tests/workflows/uuid_v8_test\.sh|tests/workflows/standards_owner_test\.sh|tests/workflows/governance_policy_test\.sh|\.machine_readable/standards-repo\.txt|scripts/canon-pin-check\.sh)$'

files() { # DIR — the tree's files, one per line (tracked, else every regular file)
    if git -C "$1" rev-parse --is-inside-work-tree >/dev/null 2>&1 && [[ -n "$(git -C "$1" ls-files | head -1)" ]]; then git -C "$1" ls-files
    else (cd "$1" && find . -type f -not -path './.git/*' | sed 's#^\./##'); fi
}

# scan DIR — prints one line per violation: "<file>:<line>: <message>". Empty output means clean.
scan() {
    local dir="$1" f
    while IFS= read -r f; do
        [[ -f "$dir/$f" && ! -L "$dir/$f" ]] || continue
        # 1. workflow uses:/repository: lines (comments excluded: a commented example is documentation)
        case "$f" in
            .github/workflows/*.yml|.github/workflows/*.yaml)
                grep -nE "^[[:space:]-]*(uses|repository):[[:space:]]*['\"]?[A-Za-z0-9_.-]+/${NAME}([/@'\" ]|\$)" "$dir/$f" 2>/dev/null \
                | while IFS=: read -r ln rest; do
                    o="$(sed -E "s#^[[:space:]-]*(uses|repository):[[:space:]]*['\"]?([A-Za-z0-9_.-]+)/${NAME}.*#\2#" <<<"$rest")"
                    [[ "$o" == "$OWNER" ]] && continue
                    if [[ "$o" == "$FORMER" ]]; then echo "$f:$ln: names $o/$NAME: the standards owner moved to $OWNER; a call to the old owner starts no jobs"
                    else echo "$f:$ln: names $o/$NAME, not the canonical $SLUG"; fi
                done ;;
        esac
        # 2. URLs of another owner's standards, anywhere but the allowed history/data files
        grep -nEo "(github\.com|raw\.githubusercontent\.com|api\.github\.com/repos)/[A-Za-z0-9_.-]+/${NAME}" "$dir/$f" 2>/dev/null \
        | while IFS=: read -r ln hit; do
            o="$(sed -E "s#.*/([A-Za-z0-9_.-]+)/${NAME}\$#\1#" <<<"$hit")"
            [[ "$o" == "$OWNER" ]] && continue
            [[ "$o" == "$FORMER" && "$f" =~ $FORMER_OK ]] && continue
            if [[ "$o" == "$FORMER" ]]; then echo "$f:$ln: a URL of $o/$NAME: the standards owner moved to $OWNER"
            else echo "$f:$ln: a URL of $o/$NAME, not the canonical $SLUG"; fi
        done
        # 3. the former owner's slug anywhere else
        if [[ ! "$f" =~ $FORMER_OK ]]; then
            grep -nF "$FORMER/$NAME" "$dir/$f" 2>/dev/null | grep -vE "^[0-9]+:[[:space:]-]*(uses|repository):" | cut -d: -f1 | while read -r ln; do
                echo "$f:$ln: names $FORMER/$NAME: the standards owner moved to $OWNER (history belongs in the allowed list of this test, with a reason)"
            done
        fi
    done < <(files "$dir")
}

# --- the real tree ------------------------------------------------------------------------------
out="$(scan "$REPO")"
if [[ -z "$out" ]]; then ok "every uses:/repository: and URL naming standards names $SLUG; the former owner appears only where it is history or data"
else bad "the tree names the standards owner inconsistently:"; printf '%s\n' "$out" | sed 's/^/        /' >&2; fi
n_wf="$(files "$REPO" | grep -cE '^\.github/workflows/.*\.ya?ml$' || true)"
n_refs="$(cat "$REPO"/.github/workflows/*.yml 2>/dev/null | grep -cE "^[[:space:]-]*(uses|repository):[[:space:]]*['\"]?[A-Za-z0-9_.-]+/${NAME}([/@'\" ]|\$)" || true)"
if [[ "$n_refs" -ge 1 ]]; then ok "the scan is not vacuous: $n_refs workflow line(s) naming $NAME across $n_wf workflow file(s) were checked"
else bad "no workflow line names $NAME: the scan checked nothing (is the template's pattern still right?)"; fi

# --- controls: the same scan over planted trees --------------------------------------------------
mk() { local d="$WORK/$1"; rm -rf "$d"; mkdir -p "$d/.github/workflows"; printf '%s' "$d"; }
d=$(mk clean); printf 'jobs:\n  g:\n    steps:\n      - uses: actions/checkout@abc\n        with:\n          repository: %s\n' "$SLUG" > "$d/.github/workflows/a.yml"
if [[ -z "$(scan "$d")" ]]; then ok "control: a workflow naming $SLUG is clean"; else bad "control: a clean tree was reported"; fi
d=$(mk forged); printf 'jobs:\n  g:\n    uses: someone-else/%s/.github/workflows/governance-reusable.yml@0123456789abcdef0123456789abcdef01234567\n' "$NAME" > "$d/.github/workflows/a.yml"
out="$(scan "$d")"; if grep -q "names someone-else/$NAME, not the canonical $SLUG" <<<"$out"; then ok "control: a forged owner in a workflow call is reported"; else bad "control: a forged owner was not reported"; fi
d=$(mk former); printf 'jobs:\n  g:\n    steps:\n      - uses: actions/checkout@abc\n        with:\n          repository: %s/%s\n' "$FORMER" "$NAME" > "$d/.github/workflows/a.yml"
out="$(scan "$d")"; if grep -q "the standards owner moved to $OWNER" <<<"$out"; then ok "control: the former owner in a workflow is reported as moved"; else bad "control: the former owner was not reported"; fi
d=$(mk url); mkdir -p "$d/scripts"; printf 'curl https://raw.githubusercontent.com/someone-else/%s/main/x\n' "$NAME" > "$d/scripts/x.sh"
out="$(scan "$d")"; if grep -q "a URL of someone-else/$NAME" <<<"$out"; then ok "control: a forged owner in a script URL is reported"; else bad "control: a forged URL was not reported"; fi
d=$(mk prose); mkdir -p "$d/docs"; printf 'see %s/%s for the canon\n' "$FORMER" "$NAME" > "$d/docs/a.adoc"
out="$(scan "$d")"; if grep -q "docs/a.adoc:1: names $FORMER/$NAME" <<<"$out"; then ok "control: the former owner's slug in a doc is reported"; else bad "control: the former owner in a doc was not reported"; fi
d=$(mk history); printf '* fixed in %s/%s#1\n' "$FORMER" "$NAME" > "$d/CHANGELOG.adoc"
if [[ -z "$(scan "$d")" ]]; then ok "control: the former owner in the CHANGELOG (history) is allowed"; else bad "control: history was reported"; fi
d=$(mk commented); printf '# example: uses: someone-else/%s/x@abc\njobs: {}\n' "$NAME" > "$d/.github/workflows/a.yml"
if [[ -z "$(scan "$d")" ]]; then ok "control: a commented example is not a call"; else bad "control: a commented example was reported"; fi
# the source itself: malformed values are refused
printf 'one/standards\ntwo/standards\n' > "$WORK/bad.txt"; mkdir -p "$WORK/m/.machine_readable"; cp "$WORK/bad.txt" "$WORK/m/.machine_readable/standards-repo.txt"
if bash "$REPO/scripts/standards-repo.sh" "$WORK/m" >/dev/null 2>&1; then bad "control: two values in the source were accepted"; else ok "control: a source holding two values is refused"; fi
printf 'not a slug\n' > "$WORK/m/.machine_readable/standards-repo.txt"
if bash "$REPO/scripts/standards-repo.sh" "$WORK/m" >/dev/null 2>&1; then bad "control: a malformed value was accepted"; else ok "control: a malformed value is refused"; fi

echo ""
if [[ "$fails" -eq 0 ]]; then echo "standards_owner_test: $n checks passed"; exit 0; fi
echo "standards_owner_test: $fails of $n checks FAILED" >&2; exit 1
