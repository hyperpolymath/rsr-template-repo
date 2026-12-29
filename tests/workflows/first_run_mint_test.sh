#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Fixtures for scripts/first-run-mint.sh. The mint itself is faked (`just`
# on PATH records its answers and performs the identity writes repo-init
# would), so these tests judge the hook alone: no-op when minted, mint when the
# deed names another owner or repository, no second mint of a renamed
# repository, fail closed on anything unknown, verify-or-refuse after the mint,
# and publish without force and without touching a workflow file.
set -euo pipefail
repo="$(git rev-parse --show-toplevel)"
script="$repo/scripts/first-run-mint.sh"
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail=0
check() { # check NAME CONDITION...
    local name="$1"; shift
    if "$@"; then echo "PASS: $name"; else echo "FAIL: $name" >&2; fail=1; fi
}

# A fake `just`: log answers, then do the identity writes repo-init does.
mkdir -p "$work/bin"
cat > "$work/bin/just" <<'FAKE_JUST'
#!/usr/bin/env bash
set -euo pipefail
[ "$1" = repo-init ] || { echo "fake just: unexpected $*" >&2; exit 2; }
printf '%s\n' "PROJECT_NAME=$PROJECT_NAME" "REPO=$REPO" "OWNER=$OWNER" \
    "AUTHOR=$AUTHOR" "AUTHOR_EMAIL=$AUTHOR_EMAIL" "CONFIRM=$CONFIRM" \
    "RSR_NON_INTERACTIVE=$RSR_NON_INTERACTIVE" > just-answers.txt
rm -f -- *_chora.deed
cat > "${REPO}_chora.deed" <<EOF
(repo-deed
  :canonical-name "${REPO}"
  :repo-uuid #uuid"$(bash "$UUID8" chora-registry "github.com/${OWNER}/${REPO}")"
  (identity
    :owner "${FAKE_WRONG_OWNER:-$OWNER}"))
EOF
mkdir -p .github docs
printf '* @%s\n' "$OWNER" > .github/CODEOWNERS
printf '= Maintainers\n\n| %s\n| https://github.com/%s[@%s]\n' \
    "$AUTHOR" "$OWNER" "$OWNER" > docs/MAINTAINERS.adoc
FAKE_JUST
chmod +x "$work/bin/just"

fixture() { # fixture DIR DEED_NAME CANONICAL [OWNER [CLAUSE]]
    mkdir -p "$work/$1"
    printf '(repo-deed\n  :canonical-name "%s"\n  :repo-uuid #uuid"11111111-1111-8111-8111-111111111111"%s%s)\n' \
        "$3" "${4:+$'\n'  (identity :owner \"$4\")}" "${5:+$'\n'  $5}" > "$work/$1/$2"
}
run() { # run DIR SLUG [extra env...]   (MODE=decide|publish picks the mode)
    local dir="$1" slug="$2"; shift 2
    (cd "$work/$dir" && env -i PATH="$work/bin:/usr/bin:/bin" HOME="$work" \
        UUID8="$repo/scripts/uuid-v8.sh" GITHUB_REPOSITORY="$slug" "$@" \
        bash "$script" ${MODE:+"$MODE"})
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


# 4. The owner is part of the identity: same name, another owner -> mint.
fixture owner rsr-template-repo_chora.deed rsr-template-repo hyperpolymath
run owner another-owner/rsr-template-repo > "$work/owner.out"
check "same name under another owner mints" grep -q 'minted another-owner/rsr-template-repo' "$work/owner.out"
run owner another-owner/rsr-template-repo > "$work/owner2.out"
check "and is a no-op afterwards" grep -q 'already minted, no-op' "$work/owner2.out"
fixture template rsr-template-repo_chora.deed rsr-template-repo hyperpolymath
run template hyperpolymath/rsr-template-repo > "$work/template.out"
check "the template itself is a no-op" grep -q 'already minted, no-op' "$work/template.out"
run template Hyperpolymath/RSR-template-repo > "$work/case.out"
check "a difference in letter case alone is a no-op" grep -q 'already minted, no-op' "$work/case.out"

# 5. A minted repository that was renamed or moved is never minted again.
fixture renamed old-name_chora.deed old-name hyperpolymath '(mint-answers :repo "old-name")'
before="$(cat "$work/renamed/old-name_chora.deed")"
for slug in hyperpolymath/new-name another-owner/old-name; do
    run renamed "$slug" > "$work/renamed.out"
    check "minted repo now at $slug is not minted again" grep -q '^::warning::.*Not minting it again' "$work/renamed.out"
done
check "renamed repo: just never runs" test ! -e "$work/renamed/just-answers.txt"
check "renamed repo: deed untouched" test "$before" = "$(cat "$work/renamed/old-name_chora.deed")"

# 6. decide answers for the workflow and writes nothing else.
decide() { : > "$work/gh-output"; MODE=decide run "$1" "$2" GITHUB_OUTPUT="$work/gh-output" > "$work/decide.out"; cat "$work/gh-output"; }
fixture fresh rsr-template-repo_chora.deed rsr-template-repo hyperpolymath
check "decide: unminted child is mint=true" test "$(decide fresh stuff-of-awe/awesome-janus)" = mint=true
check "decide: runs no mint" test ! -e "$work/fresh/just-answers.txt"
check "decide: template is mint=false" test "$(decide fresh hyperpolymath/rsr-template-repo)" = mint=false
check "decide: renamed repo is mint=false" test "$(decide renamed hyperpolymath/new-name)" = mint=false
if MODE=nonsense run fresh a/b > "$work/mode.out" 2>&1; then echo "FAIL: an unknown mode was accepted" >&2; fail=1
else check "unknown mode refused" grep -q 'usage:' "$work/mode.out"; fi

# 7. A mint that names someone else is caught by the identity gate.
fixture wrong rsr-template-repo_chora.deed rsr-template-repo hyperpolymath
if run wrong stuff-of-awe/awesome-janus FAKE_WRONG_OWNER=somebody-else > "$work/wrong.out" 2>&1; then
    echo "FAIL: a mint with the wrong owner was accepted" >&2; fail=1
else check "mint with the wrong owner refused" grep -q 'does not name stuff-of-awe/awesome-janus' "$work/wrong.out"; fi

# 8. publish, against a local remote.
published() { # published DIR [protect]   a remote, a clone with a first commit, and an uncommitted mint
    git init -q --bare -b main "$work/$1.git"
    git init -q -b main "$work/$1"
    (cd "$work/$1" && git remote add origin "$work/$1.git" && mkdir -p .github/workflows \
        && echo 'on: push' > .github/workflows/a.yml && echo one > file \
        && git add -A && git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m first \
        && git push -q origin main && echo two > file)
    if [ "${2:-}" = protect ]; then
        cat > "$work/$1.git/hooks/update" <<'HOOK'
#!/bin/sh
[ "$1" != refs/heads/main ] || { echo "main takes pull requests only" >&2; exit 1; }
HOOK
        chmod +x "$work/$1.git/hooks/update"
    fi
}
at() { git -C "$work/$1.git" show "$2:file" 2>/dev/null || true; }
export MODE=publish
published open
run open o/r REF=main > "$work/open.out" 2>&1
check "publish: open main receives the mint" test "$(at open main)" = two
published ruled protect
if run ruled o/r REF=main > "$work/ruled.out" 2>&1; then echo "FAIL: a refused push was reported as success" >&2; fail=1; fi
check "publish: protected main is unchanged" test "$(at ruled main)" = one
check "publish: the mint waits on its own branch" test "$(at ruled first-run-mint)" = two
check "publish: the link to the pull request is printed" \
    grep -qF 'https://github.com/o/r/compare/main...first-run-mint?expand=1' "$work/ruled.out"
git -C "$work/ruled" reset -q --hard origin/main; echo three > "$work/ruled/file"
if run ruled o/r REF=main > "$work/ruled2.out" 2>&1; then echo "FAIL: a second refused push was reported as success" >&2; fail=1; fi
check "publish: an earlier mint branch is not overwritten" test "$(at ruled first-run-mint)" = two
published flows
echo 'on: pull_request' > "$work/flows/.github/workflows/a.yml"
if run flows o/r REF=main > "$work/flows.out" 2>&1; then echo "FAIL: a changed workflow file was published" >&2; fail=1; fi
check "publish: a changed workflow file is refused by name" grep -qF '.github/workflows/a.yml' "$work/flows.out"
check "publish: and nothing was pushed" test "$(at flows main)" = one
published same; echo one > "$work/same/file"
if run same o/r REF=main > "$work/same.out" 2>&1; then echo "FAIL: an empty mint was published" >&2; fail=1; fi
check "publish: a mint that changed nothing is refused" grep -q 'changed nothing' "$work/same.out"
unset MODE

[ "$fail" -eq 0 ] || exit 1
echo "PASS: first-run mint hook (no-op / mint / idempotent / renamed / publish / fail-closed)"
