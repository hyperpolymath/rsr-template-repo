#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# The just recipes under build/just/ run under whatever bash the contributor
# has, and macOS ships Bash 3.2. The case-conversion expansions ${var,,} ${var^^}
# (and their single-character forms ${var,} ${var^}) are Bash 4 only and fail
# there with "bad substitution". Use `printf '%s' "$X" | tr '[:upper:]' '[:lower:]'`
# or a `case` pattern instead. This lint fails, naming file:line, if any
# build/just/*.just file uses one.
# Control: the same check run on a planted file containing ${X,,} must detect it,
# so the lint cannot pass because the grep stopped matching.
set -uo pipefail
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
cd "$repo" || exit 1
fail=0
bad() { echo "FAIL: $*" >&2; fail=1; }

# Matches ${name,} ${name,,} ${name^} ${name^^}, optionally with a pattern.
pattern='\$\{[A-Za-z_][A-Za-z_0-9]*(\[[^]]*\])?(,,?|\^\^?)[^}]*\}'

# Prints file:line:text for each hit in the files given; returns 0 if any.
scan() { grep -nHE "$pattern" "$@"; }

# Negative control: a planted offender must be detected.
tmp=$(mktemp -d) || { echo "FAIL: mktemp" >&2; exit 1; }
trap 'rm -rf "$tmp"' EXIT
for planted in "\${X,,}" "\${X^^}" "\${X,}" "\${X^}" "\${REPO,,}" "\${a[0],,}"; do
    printf 'recipe:\n    #!/usr/bin/env bash\n    v="%s"\n' "$planted" > "$tmp/planted.just"
    if scan "$tmp/planted.just" >/dev/null; then echo "PASS: control: planted $planted is detected"
    else bad "control: planted $planted was NOT detected; the lint is broken"; fi
done
# Positive control: the portable forms must not be flagged.
printf "r:\\n    v=\"\$(printf %%s \"\$X\" | tr \"[:upper:]\" \"[:lower:]\")\"\\n    case \"\$a\" in [yY]*) v=1 ;; esac\\n    w=\"\${X//[._]/-}\"\\n" > "$tmp/clean.just"
if scan "$tmp/clean.just" >/dev/null; then bad "control: portable forms were wrongly flagged"
else echo "PASS: control: portable forms are not flagged"; fi

shopt -s nullglob
files=(build/just/*.just scripts/check-identity-matches-repo.sh scripts/check-repo-slug.sh scripts/image-name.sh scripts/pages-root-url.sh)
# scripts/lock-sync-fix.sh is not listed: it needs `declare -A` (Bash 4) regardless.
for f in "${files[@]}"; do [ -e "$f" ] || { bad "listed file missing: $f"; }; done
[ "${#files[@]}" -gt 0 ] || { bad "no build/just/*.just files found; the lint would pass vacuously"; exit 1; }
if hits=$(scan "${files[@]}"); then
    while IFS= read -r l; do bad "Bash 4 case-conversion expansion (breaks Bash 3.2): $l"; done <<<"$hits"
else
    echo "PASS: no Bash 4 case-conversion expansion in ${#files[@]} files (build/just/*.just, scripts/check-repo-slug.sh, scripts/image-name.sh, scripts/pages-root-url.sh)"
fi

# --- empty-array expansion under `set -u` (macOS Bash 3.2) -----------------------------------------
# On Bash 3.2 (and earlier than 4.4) "${arr[@]}" of an EMPTY array is an unbound-variable error under
# `set -u`; the portable form is ${arr[@]+"${arr[@]}"}. provision-lib.sh's first() builds `x` empty
# whenever no sub-workspace is declared (the normal case) and then expands it, so a bare expansion made
# detection fail on macOS and fall back to `docs`. NOTE: this machine's bash is newer than 4.4, where the
# bare form does not fail, so the RUNTIME smoke below cannot reproduce the bug; the lint on the function
# body is what guards the form. A planted bare expansion must be detected, so the lint cannot rot.
lib=build/just/provision-lib.sh
body=$(sed -n '/^first() {/,/^}/p' "$lib")
if [ -z "$body" ]; then bad "could not extract first() from $lib; the empty-array lint would pass vacuously"
else
    bare_re='"\$\{x\[@\]\}"'
    guard_re='\$\{x\[@\]\+"\$\{x\[@\]\}"\}'
    bare=$(printf '%s\n' "$body" | sed -E 's/\$\{x\[@\]\+"\$\{x\[@\]\}"\}//g' | grep -cE "$bare_re" || true)
    if printf '%s\n' "$body" | grep -qE "$guard_re" && [ "$bare" -eq 0 ]; then
        echo "PASS: first() expands its possibly-empty array only in the guarded form"
    else bad "first() must expand x as \${x[@]+\"\${x[@]}\"} (a bare \"\${x[@]}\" is an unbound variable under set -u on Bash 3.2)"; fi
    # shellcheck disable=SC2016  # the planted text is a literal on purpose
    planted=$(printf '%s\n' 'find . "${x[@]}" -name a' | grep -cE "$bare_re" || true)
    if [ "$planted" -eq 1 ]; then echo "PASS: control: a planted bare \"\${x[@]}\" is detected"
    else bad "control: the bare-expansion pattern stopped matching"; fi
fi
# Runtime smoke (cannot fail the bug on this bash, see above): detection with no workspaces declared
# (x empty) must still find a marker.
sm=$(mktemp -d) || { echo "FAIL: mktemp" >&2; exit 1; }
trap 'rm -rf "$tmp" "$sm"' EXIT
mkdir -p "$sm/build/just"; cp "$lib" "$sm/build/just/"; printf '[package]\nname = "s"\n' > "$sm/Cargo.toml"
if [ "$(cd "$sm" && bash -u build/just/provision-lib.sh langs 2>&1 | tr '\n' ' ')" = "rust " ]; then
    echo "PASS: runtime smoke: detection with an empty exclusion array finds rust (bash ${BASH_VERSION%%(*})"
else bad "runtime smoke: detection with an empty exclusion array did not find rust"; fi
exit "$fail"
