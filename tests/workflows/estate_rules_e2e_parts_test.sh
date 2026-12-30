#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Copyright (c) 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# estate-rules-e2e runs its tests in parallel parts. A step whose `if:` names a part that is not
# in the matrix is skipped in every part, and the job is still green. This holds, on the workflow
# text: every step that runs tests/e2e/* names one listed part, every listed part runs a test, and
# the five tests of the job before the split are all still there.
#
# Usage: bash tests/workflows/estate_rules_e2e_parts_test.sh      Exit: 0 pass, 1 failure
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WF="$ROOT/.github/workflows/estate-rules.yml"
WORK="$(mktemp -d)"
trap 'rm -rf -- "$WORK"' EXIT
fails=0

# check FILE: prints one line per fault, nothing when the job is sound.
check() {
    awk '
        function step_end() {
            if (test != "") {
                if (part == "") print test ": its step names no part"
                else if (!(part in listed)) print test ": part \"" part "\" is not in the matrix"
                else used[part] = 1
                seen[test] = 1
            }
            test = ""; part = ""
        }
        /^  [A-Za-z0-9_-]+:/ { if (job) step_end(); job = ($1 == "estate-rules-e2e:") }
        !job || /^ *#/ { next }
        /^        part: \[/ {
            s = $0; gsub(/^[^[]*\[|\].*$|,/, " ", s); n = split(s, p, " ")
            for (i = 1; i <= n; i++) if (p[i] != "") listed[p[i]] = 1
        }
        /^      - / { step_end() }
        /^        if: / {
            if (match($0, /^        if: \$\{\{ matrix\.part == \047[a-z]+\047 \}\}$/)) {
                split($0, q, "\047"); part = q[2]
            } else part = "?" $0
        }
        match($0, /tests\/e2e\/[a-z_]+\.sh/) { test = substr($0, RSTART, RLENGTH) }
        END {
            if (job) step_end()
            for (i in listed) if (!(i in used)) print "part \"" i "\" runs no test"
            m = split("use_template_mint chain_mint upgrade docs_mint pruned_seam_claims", w, " ")
            for (i = 1; i <= m; i++) if (!(("tests/e2e/" w[i] "_test.sh") in seen)) print "tests/e2e/" w[i] "_test.sh is not run"
        }' "$1"
}

got="$(check "$WF")"
if [ -z "$got" ]; then echo "  PASS: every end-to-end test runs in one listed part"
else echo "  FAIL: $got" >&2; fails=$((fails + 1)); fi

# Controls: each edit must change the file AND be reported.
control() { # control NAME WANT SED-EXPRESSION
    sed "$3" "$WF" > "$WORK/wf.yml"
    if cmp -s "$WF" "$WORK/wf.yml"; then
        echo "  FAIL: control '$1' changed nothing" >&2; fails=$((fails + 1))
    elif check "$WORK/wf.yml" | grep -F -- "$2" >/dev/null; then echo "  PASS: control: $1 is reported"
    else echo "  FAIL: control: $1 was not reported" >&2; fails=$((fails + 1)); fi
}
control "a misspelt part" 'part "chian" is not in the matrix' "s/matrix.part == 'chain'/matrix.part == 'chian'/"
control "a part dropped from the matrix" 'part "pruned" is not in the matrix' 's/part: \[template, chain, pruned\]/part: [template, chain]/'
control "a part with no test" 'part "spare" runs no test' 's/part: \[template,/part: [spare, template,/'
control "a step with no part" 'chain_mint_test.sh: its step names no part' "/matrix.part == 'chain'/d"
control "a test no longer run" 'upgrade_test.sh is not run' '/tests\/e2e\/upgrade_test.sh/d'

if [ "$fails" -eq 0 ]; then echo "estate_rules_e2e_parts_test: all checks passed"; exit 0; fi
echo "estate_rules_e2e_parts_test: $fails check(s) FAILED" >&2
exit 1
