#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Fixtures for scripts/first-run-mint.sh. The mint itself is stubbed (`just`
# on PATH records its answers and performs the identity writes repo-init
# would), so these tests judge the hook's decision logic only: no-op when
# minted, mint when the deed names another repository, fail closed on
# anything unknown, and verify-or-refuse after the mint.
set -euo pipefail
repo="$(git rev-parse --show-toplevel)"
script="$repo/scripts/first-run-mint.sh"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail=0
check() { # check NAME CONDITION...
    local name="$1"; shift
    if "$@"; then echo "PASS: $name"; else echo "FAIL: $name" >&2; fail=1; fi
}

# Stub `just`: log answers, then do the identity writes repo-init does.
mkdir -p "$work/bin"
cat > "$work/bin/just" <<'STUB'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = repo-init ] || { echo "stub just: unexpected $*" >&2; exit 2; }
printf '%s\n' "PROJECT_NAME=$PROJECT_NAME" "REPO=$REPO" "OWNER=$OWNER" \
    "AUTHOR=$AUTHOR" "AUTHOR_EMAIL=$AUTHOR_EMAIL" "CONFIRM=$CONFIRM" \
    "RSR_NON_INTERACTIVE=$RSR_NON_INTERACTIVE" > just-answers.txt
rm -f -- *_chora.deed
cat > "${REPO}_chora.deed" <<EOF
(repo-deed
  :canonical-name "${REPO}"
  :repo-uuid #uuid"00000000-0000-8000-8000-000000000000")
EOF
mkdir -p .github docs
printf '* @%s\n' "$OWNER" > .github/CODEOWNERS
printf '= Maintainers\n\n| %s\n| https://github.com/%s[@%s]\n' \
    "$AUTHOR" "$OWNER" "$OWNER" > docs/MAINTAINERS.adoc
STUB
chmod +x "$work/bin/just"

fixture() { # fixture DIR DEED_NAME CANONICAL
    mkdir -p "$work/$1"
    printf '(repo-deed\n  :canonical-name "%s"\n  :repo-uuid #uuid"11111111-1111-8111-8111-111111111111")\n' \
        "$3" > "$work/$1/$2"
}
run() { # run DIR SLUG [extra env...]
    local dir="$1" slug="$2"; shift 2
    (cd "$work/$dir" && env -i PATH="$work/bin:/usr/bin:/bin" \
        GITHUB_REPOSITORY="$slug" "$@" bash "$script")
}

# 1. Already minted: canonical-name == repository -> no-op, just never runs.
fixture minted awesome-janus_chora.deed awesome-janus
run minted stuff-of-awe/awesome-janus > "$work/minted.out"
check "minted repo is a no-op" grep -q 'already minted, no-op' "$work/minted.out"
check "no-op never calls just" test ! -e "$work/minted/just-answers.txt"

# 2. Unminted child: deed names the template -> mint with derived answers.
fixture child rsr-template-repo_chora.deed rsr-template-repo
run child stuff-of-awe/awesome-janus GITHUB_REPOSITORY_OWNER_ID=12345 \
    > "$work/child.out"
check "unminted child mints" grep -q 'minted stuff-of-awe/awesome-janus' "$work/child.out"
check "answers carry owner/repo" grep -qx 'OWNER=stuff-of-awe' "$work/child/just-answers.txt"
check "project name title-cased" grep -qx 'PROJECT_NAME=Awesome Janus' "$work/child/just-answers.txt"
check "author defaults to owner" grep -qx 'AUTHOR=stuff-of-awe' "$work/child/just-answers.txt"
check "email defaults to noreply" \
    grep -qx 'AUTHOR_EMAIL=12345+stuff-of-awe@users.noreply.github.com' "$work/child/just-answers.txt"
check "deed renamed for the child" test -f "$work/child/awesome-janus_chora.deed"
check "CODEOWNERS names the owner" grep -qx '\* @stuff-of-awe' "$work/child/.github/CODEOWNERS"

# 2b. Idempotent: running the hook again on the minted child is a no-op.
rm "$work/child/just-answers.txt"
run child stuff-of-awe/awesome-janus > "$work/child2.out"
check "second run is a no-op" grep -q 'already minted, no-op' "$work/child2.out"
check "second run never calls just" test ! -e "$work/child/just-answers.txt"

# 3. Unknown identity fails closed, by name, writing nothing.
fixture nodeed placeholder.txt whatever
rm "$work/nodeed/placeholder.txt"
if run nodeed stuff-of-awe/awesome-janus > "$work/nodeed.out" 2>&1; then
    echo "FAIL: no deed was accepted" >&2; fail=1
else
    check "no deed refused by name" grep -q 'exactly one' "$work/nodeed.out"
fi
fixture twodeed a_chora.deed a
printf '(repo-deed :canonical-name "b")\n' > "$work/twodeed/b_chora.deed"
if run twodeed stuff-of-awe/awesome-janus > "$work/twodeed.out" 2>&1; then
    echo "FAIL: two deeds were accepted" >&2; fail=1
else
    check "two deeds refused by name" grep -q 'exactly one' "$work/twodeed.out"
fi
mkdir -p "$work/noname"
printf '(repo-deed :repo-uuid #uuid"11111111-1111-8111-8111-111111111111")\n' \
    > "$work/noname/x_chora.deed"
if run noname stuff-of-awe/awesome-janus > "$work/noname.out" 2>&1; then
    echo "FAIL: deed without canonical-name was accepted" >&2; fail=1
else
    check "missing canonical-name refused" grep -q 'no :canonical-name' "$work/noname.out"
fi
fixture badslug rsr-template-repo_chora.deed rsr-template-repo
if run badslug 'not a slug' > "$work/badslug.out" 2>&1; then
    echo "FAIL: malformed slug was accepted" >&2; fail=1
else
    check "malformed slug refused" grep -q 'not owner/repo' "$work/badslug.out"
fi
check "refusals never call just" test ! -e "$work/badslug/just-answers.txt"

[ "$fail" -eq 0 ] || exit 1
echo "PASS: first-run mint hook decisions (no-op / mint / idempotent / fail-closed)"
