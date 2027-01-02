#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# root_shape_equivalence_test.sh — check-root-shape.sh (and every existing
# deed-field.sh mode) behaves byte for byte as it did at REF, the commit before
# the one-pass deed read: stdout, stderr and exit code, under mawk and gawk, on
# the template tree, on a minted tree and on negative fixtures.
#
# This pins a performance refactor. A change that is MEANT to alter what the
# gate decides or prints retires this test (or moves REF) in the same change.
#
# Runs on the template tree only. Needs the mint's tools (just >= 1.42, nickel,
# yq): a missing one fails the test, it does not skip it.
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
REF=e87fca38d0ca6596a8215788f8f44ef42e1c96da
if ! bash "$REPO/scripts/is-template-tree.sh" "$REPO"; then
    echo "SKIP: root-shape equivalence (not the template tree; is-template-tree.sh says no)"
    exit 0
fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
fail() { echo "FAIL: $1" >&2; exit 1; }
g() { git -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false "$@"; }

for tool in just nickel yq mawk gawk sha256sum; do
    command -v "$tool" >/dev/null 2>&1 || fail "$tool is required"
done
for flavour in mawk gawk; do
    mkdir -p "$WORK/awk-$flavour"
    ln -s "$(command -v "$flavour")" "$WORK/awk-$flavour/awk"
done

# ── the reference scripts, from history (CI checks out at depth 1) ──────────
git -C "$REPO" cat-file -e "$REF^{commit}" 2>/dev/null \
    || git -C "$REPO" fetch -q --depth=1 origin "$REF" \
    || fail "cannot obtain the reference commit $REF"
mkdir -p "$WORK/ref"
for s in check-root-shape.sh deed-field.sh; do
    git -C "$REPO" show "$REF:scripts/$s" > "$WORK/ref/$s"
done
NEW="$REPO/scripts"

# ── comparing one tree ──────────────────────────────────────────────────────
CASES=0
# run_one <out-prefix> <script> <tree>
run_one() {
    local prefix="$1" script="$2" tree="$3" rc=0
    bash "$script" "$tree" > "$prefix.out" 2> "$prefix.err" || rc=$?
    echo "$rc" > "$prefix.rc"
}
# same_gate <label> <tree> <expected rc> [new script dir]
same_gate() {
    local label="$1" tree="$2" want="$3" newdir="${4:-$NEW}" fl part rc
    for fl in mawk gawk; do
        PATH="$WORK/awk-$fl:$PATH" run_one "$WORK/a" "$WORK/ref/check-root-shape.sh" "$tree"
        PATH="$WORK/awk-$fl:$PATH" run_one "$WORK/b" "$newdir/check-root-shape.sh" "$tree"
        for part in out err rc; do
            cmp -s "$WORK/a.$part" "$WORK/b.$part" || {
                diff "$WORK/a.$part" "$WORK/b.$part" >&2 || true
                echo "DIVERGED: $label ($fl, $part)" >&2
                return 1
            }
        done
        read -r rc < "$WORK/a.rc"
        [[ "$rc" = "$want" ]] || { cat "$WORK/a.err" >&2; fail "$label: fixture gave exit $rc, expected $want"; }
    done
    CASES=$((CASES + 1))
}

# ── the template tree: this checkout, committed or not ──────────────────────
T="$WORK/template"
mkdir -p "$T"
(cd "$REPO" && git ls-files -z --cached --others --exclude-standard \
    | while IFS= read -r -d '' f; do { [[ -e "$f" ]] || [[ -L "$f" ]]; } && printf '%s\0' "$f"; done \
    | tar --null -T - -cf -) | tar -x -C "$T"
g -C "$T" init -q -b main
g -C "$T" add -f -A
g -C "$T" commit -q -m "template under test"

# ── a minted tree: the real non-interactive mint of that tree ───────────────
M="$WORK/minted"
g clone -q --no-local "$T" "$M"
g -C "$M" remote set-url origin git@github.com:example-owner/mint-check.git
mkdir -p "$WORK/cfg"
(cd "$M" && env -i PATH="$PATH" HOME="$HOME" TMPDIR="${TMPDIR:-/tmp}" \
    ${RUSTUP_HOME:+RUSTUP_HOME="$RUSTUP_HOME"} ${CARGO_HOME:+CARGO_HOME="$CARGO_HOME"} \
    XDG_CONFIG_HOME="$WORK/cfg" GIT_CONFIG_GLOBAL="$WORK/cfg/gitconfig" GIT_CONFIG_NOSYSTEM=1 \
    RSR_NON_INTERACTIVE=1 RSR_TEMPLATE_URL="$T" RSR_MINT_TOOL_CACHE="$WORK/tools" \
    PROJECT_NAME="Mint Check" REPO=mint-check OWNER=example-owner \
    AUTHOR="Example Author" AUTHOR_EMAIL=author@example.org \
    PROJECT_DESCRIPTION="Equivalence fixture" \
    timeout 900 just repo-init </dev/null) > "$WORK/mint.log" 2>&1 \
    || { tail -30 "$WORK/mint.log" >&2; fail "the mint failed"; }
[[ -f "$M/mint-check_chora.deed" ]] || fail "the mint left no mint-check_chora.deed"

# copy <src> — a fresh copy of a tree, its path in C
copy() { local src="$1"; C="$WORK/case"; rm -rf "$C"; cp -a "$src" "$C"; }
deed_of() { local dir="$1"; bash "$WORK/ref/deed-field.sh" --find "$dir"; }

for base in "$T" "$M"; do
    name="${base##*/}"
    same_gate "$name: clean" "$base" 0
    copy "$base"; : > "$C/STRAY.adoc"; mkdir "$C/stray dir"; : > "$C/stray dir/x"
    same_gate "$name: extra root entries" "$C" 1
    copy "$base"; mkdir "$C/affinescript"; : > "$C/affinescript/x"
    same_gate "$name: capability-gated extra (hint)" "$C" 1
    copy "$base"; rm "$C/README.adoc"
    same_gate "$name: missing required entry" "$C" 1
    copy "$base"; cp "$(deed_of "$C")" "$C/second_chora.deed"
    same_gate "$name: two deeds" "$C" 2
    copy "$base"; printf '# edited\n' >> "$C/.machine_readable/template-capability-gates.toml"
    # A mint that declares no capability never consults the pin: exit 0 there.
    want=0
    bash "$WORK/ref/check-root-shape.sh" "$base" 2>/dev/null | grep -q 'capabilities from' && want=2
    same_gate "$name: bad gates pin" "$C" "$want"
done

# ── deed shapes, on the template tree ───────────────────────────────────────
PIN="$(sha256sum "$T/.machine_readable/template-capability-gates.toml" | cut -d' ' -f1)"
# Each tree also carries affinescript/, which only the gate table admits, so the
# exit code says whether the capability was read.
# shape <label> <rc> <deed text> [a2ml capability list]
shape() {
    local label="$1" rc="$2" text="$3" caps="${4:-}"
    copy "$T"
    printf '%s\n' "$text" > "$(deed_of "$C")"
    [[ -z "$caps" ]] || printf '[rsr-profile]\ncapabilities = [%s]\n' "$caps" > "$C/.machine_readable/rsr-profile.a2ml"
    mkdir "$C/affinescript"; : > "$C/affinescript/x"
    same_gate "deed: $label" "$C" "$rc"
}
canon="(canon :gates-sha256 \"$PIN\")"
shape "declared rust" 0 "(repo-deed $canon (rsr-profile :capabilities (\"affinescript\")))"
shape "no profile clause" 1 "(repo-deed $canon)"
shape "legacy a2ml beside the deed" 0 "(repo-deed $canon)" '"affinescript"'
shape "legacy a2ml, wrong pin" 2 '(repo-deed (canon :gates-sha256 "00"))' '"affinescript"'
shape "no canon clause" 0 '(repo-deed (rsr-profile :capabilities ("affinescript")))'
shape "known preset" 0 "(repo-deed $canon (rsr-profile :preset \"affinescript-app\"))"
shape "unknown preset" 2 "(repo-deed $canon (rsr-profile :preset \"nope\"))"
shape "add and remove" 1 "(repo-deed $canon (rsr-profile :capabilities (\"affinescript\" \"zig\") :add (\"bash\") :remove (\"affinescript\")))"
shape "quoted list is not read" 1 "(repo-deed $canon (rsr-profile :capabilities '(\"affinescript\")))"
shape "quoted preset" 2 "(repo-deed $canon (rsr-profile :preset '(\"x\")))"
shape "multi-line string in the clause" 0 "(repo-deed $canon (rsr-profile :why \"one
two\" :capabilities (\"affinescript\")))"
shape "strings and comments are not tokens" 1 "(repo-deed $canon ; (rsr-profile :capabilities (\"affinescript\"))
  :note \"(rsr-profile :capabilities (affinescript)) \\\" ;\")"
shape "tagged literal and repeated key" 0 "(repo-deed $canon (rsr-profile :preset #x\"affinescript-app\" :preset \"nope\"))"
shape "nested key is not the clause's" 1 "(repo-deed $canon (rsr-profile (sub :capabilities (\"affinescript\"))))"
shape "unterminated deed" 1 "(repo-deed $canon (rsr-profile :capabilities (\"affinescript\")"
shape "empty deed" 1 ""

# ── allowlist setup errors ──────────────────────────────────────────────────
copy "$T"; rm "$C/.machine_readable/root-allow.txt"
same_gate "no allowlist" "$C" 2
copy "$T"; mkdir "$C/machine-readable"; cp "$C/.machine_readable/root-allow.txt" "$C/machine-readable/"
same_gate "both allowlists" "$C" 2

# ── the one intended difference: text inside a string is never a token ──────
# REF's in-process reader split the clause on newlines, so a string holding
# lines shaped like tokens declared a capability. One pass reads it as a string.
copy "$T"
printf '(repo-deed %s (rsr-profile :why "x\nA:capabilities\n(\nSaffinescript\n)"))\n' "$canon" > "$(deed_of "$C")"
mkdir "$C/affinescript"; : > "$C/affinescript/x"
run_one "$WORK/a" "$WORK/ref/check-root-shape.sh" "$C"
run_one "$WORK/b" "$NEW/check-root-shape.sh" "$C"
[[ "$(cat "$WORK/a.rc") $(cat "$WORK/b.rc")" = "0 1" ]] \
    || fail "string-injection case: expected REF to admit (0) and the new reader to refuse (1)"

# ── every existing deed-field.sh mode is byte identical ─────────────────────
MODES=0
same_mode() {
    local fl ra rb
    for fl in mawk gawk; do
        ra=0; rb=0
        PATH="$WORK/awk-$fl:$PATH" bash "$WORK/ref/deed-field.sh" "$@" > "$WORK/a.out" 2> "$WORK/a.err" || ra=$?
        PATH="$WORK/awk-$fl:$PATH" bash "$NEW/deed-field.sh" "$@" > "$WORK/b.out" 2> "$WORK/b.err" || rb=$?
        { [[ "$ra" = "$rb" ]] && cmp -s "$WORK/a.out" "$WORK/b.out" && cmp -s "$WORK/a.err" "$WORK/b.err"; } \
            || fail "deed-field.sh $* diverged ($fl)"
    done
    MODES=$((MODES + 1))
}
DEED="$(deed_of "$T")"
printf '(repo-deed :repo-uuid #u5"github.com/o/r" (a :l (1 (2) "x\\n;") :q '"'"'(y) :b #f) (open\n' > "$WORK/odd.deed"
for d in "$DEED" "$(deed_of "$M")" "$WORK/odd.deed"; do
    for m in --strict --uuid; do same_mode "$m" "$d"; done
    for p in "" canon rsr-profile status agentic/integrity meta/maintenance-axes a absent; do
        same_mode --has "$d" "$p"
        same_mode --clause "$d" "$p"
        same_mode --kv "$d" "$p"
        for k in gates-sha256 capabilities canonical-name repo-uuid phase l q b absent; do
            same_mode "$d" "$p" "$k"
            same_mode --list "$d" "$p" "$k"
            same_mode --typed "$d" "$p" "$k"
        done
    done
done

# ── control: the comparison can fail ────────────────────────────────────────
mkdir -p "$WORK/planted"
cp "$NEW/deed-field.sh" "$WORK/planted/"
sed 's/root matches allowlist/root matches the allowlist/' "$NEW/check-root-shape.sh" > "$WORK/planted/check-root-shape.sh"
if same_gate "planted difference" "$T" 0 "$WORK/planted" 2>/dev/null; then
    fail "control: a planted one-word difference was not detected"
fi

echo "PASS: root shape behaves as at ${REF:0:7} on $CASES trees and $MODES deed-field calls (mawk and gawk)"
