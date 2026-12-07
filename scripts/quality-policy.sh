#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# quality-policy.sh — the repo-owned policy behind `just quality`.
#
# N/A IS NOT A PASS. A gating verb that ran nothing fails `quality`, with ONE typed,
# declared exemption (owner ruling 2026-12-07): a repository (or a declared workspace)
# may have a verb report N/A only if BOTH hold —
#   1. DECLARATION: its provisioning deed (.machine_readable/descriptiles/
#      provisioning_praxis.deed) says `:archetype "docs"`. The deed is read through canon's
#      parser (deed_lint.js --ast-json, deed.abnf v2.0.0), pinned by SHA-256 (see
#      scripts/deed-lint-pin.sh), never by grep: an empty field the engine merely infers as docs,
#      a comment, or odd spacing declares nothing. If the parser is unavailable, unpinned, or the
#      deed does not parse or lacks the expected shape, quality FAILS naming the cause; there is
#      no grep fallback for a declaration that grants an exemption.
#   2. EVIDENCE: no code exists in it. The engine's language detection is depth-limited,
#      so this script also scans the whole tree (excluding .git, node_modules, target,
#      vendor, third_party) for every code marker and source extension, shell, Python and
#      CommonJS included (*.sh, *.py, *.cjs). A docs repo that carries scripts must declare
#      them as a workspace (or remove them).
# A declared-docs repo that holds code fails and names it. A verb that exits non-zero
# fails, exempt or not. hygiene and test are never skipped.
#
# SHELL IS TOOLING, NOT PRODUCT (owner ruling 2026-12-07). Scripts a repository carries to build, test
# and check itself are declared, not exempted, in the same praxis deed:
#   (tooling (set :paths ("tests/**/*.sh" "scripts/**/*.sh") :check "shell")
#            (set :paths ("scripts/**/*.js") :check "js"))
# :check is a closed enum. "shell" = `bash -n` and shellcheck on every matched *.sh; "js" = a bun syntax
# check on every matched *.js/*.mjs/*.cjs. Any other value is a shape error and quality FAILS. The
# docs-only claim concerns PRODUCT code only: the whole-tree scan excludes declared workspace paths and
# the files declared tooling matches, and nothing else. The tooling gate is part of quality and cannot be
# skipped: every set's checker runs on every matched file and any failure fails quality; a set (or a path
# of a set) matching zero files is stale and FAILS; a file whose extension does not fit its set's checker
# (a .rs in a "shell" set) FAILS; a missing checker (shellcheck) FAILS. Tooling is read through the same
# pinned parser as every declaration, so a commented-out clause declares nothing.
#
# Declared sub-workspaces — `(workspaces (workspace :path "P" :archetype "A"))` in the
# same deed — are each gated by what they are: the root's scan excludes
# exactly those paths, and fmt-check/lint/test run again with PROVISION_ROOT=<path>. A
# missing path, a docs workspace holding code, a non-docs workspace holding none (stale),
# or a declaration without exactly :path and :archetype fails.
#
# PLANNED: the invariant 'declared docs => no code outside declared workspaces' is to move into
# plasma (hyperpolymath/plasma-parser-writer) as a typed rule; this script's whole-tree scan stays
# until that rule lands, then `quality` calls it.
#
# How a verb's outcome is read: from the engine's typed line on stderr,
#   PROVISION-RESULT verb=<v> outcome=<ran|na|override> langs=<a,b> archetype=<x>
# never from prose. TRANSITIONAL: an engine that does not announce `result-protocol: 1`
# (canon has not landed the patch yet) is classified by the prose 'N/A for' instead, and
# this script says so loudly, on every run, so a fallback can never be silent.
#
# Engine interfaces used (build/just/provision-lib.sh): version, deed-get, workspaces, langs,
# lang-run. An engine without them fails closed. Needs bun (canon's parser) and, unless a pinned
# deed_lint.js is at DEED_LINT or $STANDARDS_DIR, network access to fetch the pinned one
# (DEED_LINT_FETCH=0 forbids fetching).
#
# Usage: bash scripts/quality-policy.sh        (cwd = repository root; `just quality` does this)
# Exit:  0 every verb passed or was exempt | 1 a verb or a declaration failed
set -uo pipefail

ROOT="$(pwd)"
lib="$ROOT/build/just/provision-lib.sh"
rc=0
ran=0
exempt_n=0

[ -f "$lib" ] || { echo "FAIL: $lib is missing; the provisioning engine is required." >&2; exit 1; }

# --- engine capability ---------------------------------------------------------
if ! ver="$(bash "$lib" version 2>&1)"; then
    echo "FAIL: the provisioning engine does not answer 'version': ${ver}" >&2
    exit 1
fi
typed=0
printf '%s\n' "$ver" | grep -qx 'result-protocol: 1' && typed=1
if [ "$typed" -eq 0 ]; then
    echo "TRANSITIONAL: classifying by 'N/A for' text until provision-lib emits PROVISION-RESULT"
fi

# --- declarations: canon's parser, pinned; fail closed -----------------------------
had_lint="${DEED_LINT:-}"
if ! lint="$(bash "$ROOT/scripts/deed-lint-pin.sh" 2>&1)"; then
    echo "FAIL: cannot read the provisioning deed: no pinned deed parser is available." >&2
    printf '%s\n' "$lint" | sed 's/^/      /' >&2
    exit 1
fi
lint="$(printf '%s\n' "$lint" | tail -n 1)"
# A linter this script fetched is removed on exit; one the caller named (DEED_LINT) is never touched.
if [[ -z "$had_lint" ]]; then case "$lint" in "${TMPDIR:-/tmp}"/tmp.*/deed_lint.js) trap 'rm -rf -- "$(dirname "$lint")"' EXIT ;; esac; fi
export DEED_LINT="$lint"
if ! declared="$(bash "$lib" deed-get archetype 2>&1)"; then
    echo "FAIL: cannot read the provisioning deed's :archetype (the engine needs deed-get and canon's parser):" >&2
    printf '%s\n' "$declared" | sed 's/^/      /' >&2
    exit 1
fi
declared="$(printf '%s' "$declared" | tr -d '\n')"
if ! wslist="$(bash "$lib" workspaces 2>&1)"; then
    echo "FAIL: cannot read the provisioning deed's workspaces:" >&2
    printf '%s\n' "$wslist" | sed 's/^/      /' >&2
    exit 1
fi
if ! langs="$(bash "$lib" langs 2>&1)"; then
    echo "FAIL: the provisioning engine cannot detect languages: ${langs}" >&2
    exit 1
fi
langs="$(printf '%s\n' "$langs" | tr '\n' ' ' | sed 's/ *$//')"

# code_anywhere DIR [EXCLUDE...] — every code marker or source file under DIR, no depth limit.
code_anywhere() {
    local dir="$1" pr=() w
    shift
    for w in "$@"; do pr+=(-o -path "./${w%/}"); done
    find "$dir" \( -name .git -o -name node_modules -o -name target -o -name vendor -o -name third_party ${pr[@]+"${pr[@]}"} \) -prune -o -type f \( \
        -name Cargo.toml -o -name '*.rs' -o -name '*.ipkg' -o -name '*.idr' -o -name Project.toml -o -name '*.jl' \
        -o -name build.zig -o -name '*.zig' -o -name mix.exs -o -name '*.ex' -o -name '*.exs' -o -name gleam.toml -o -name '*.gleam' \
        -o -name dune-project -o -name '*.ml' -o -name '*.mli' -o -name '*.cabal' -o -name stack.yaml -o -name '*.hs' \
        -o -name '*.affine' -o -name package.json -o -name '*.js' -o -name '*.mjs' -o -name '*.cjs' -o -name '*.adb' -o -name '*.ads' \
        -o -name '*.py' -o -name '*.sh' \) -print 2>/dev/null | sort
}

# Validate the declared workspaces; print each problem. Return 1 if any.
check_workspaces() {
    local bad=0 w a hits
    while IFS=$'\t' read -r w a; do
        [ -n "$w" ] || continue
        w="${w%/}"
        case "$w" in ""|/*|..|../*|*/..|*/../*) echo "workspace '$w': path must be relative and inside the repository"; bad=1; continue ;; esac
        [ -d "$w" ] || { echo "workspace '$w': declared path does not exist"; bad=1; continue; }
        [ -n "$a" ] || { echo "workspace '$w': empty :archetype (declare it)"; bad=1; continue; }
        hits="$(code_anywhere "$w")"
        if [ "$a" = docs ] && [ -n "$hits" ]; then
            echo "workspace '$w': declared :archetype \"docs\" but holds code: $(printf '%s\n' "$hits" | head -5 | tr '\n' ' ')"
            bad=1
        elif [ "$a" != docs ] && [ -z "$hits" ]; then
            echo "workspace '$w': declared :archetype \"$a\" but holds no code (stale declaration; declare \"docs\" or remove it)"
            bad=1
        fi
    done <<< "$wslist"
    return "$bad"
}

# --- tooling: declared scripts, read through the same pinned parser ------------------------
DEED_FILE=".machine_readable/descriptiles/provisioning_praxis.deed"
tooling_rows=""
if [[ -f "$DEED_FILE" ]]; then
    if ! ast="$(bun "$DEED_LINT" --ast-json "$DEED_FILE" 2>&1)"; then
        echo "FAIL: cannot read the provisioning deed's tooling: $DEED_FILE does not parse as a deed:" >&2
        printf '%s\n' "$ast" | sed 's/^/      /' >&2
        exit 1
    fi
    if ! tooling_rows="$(printf '%s\n' "$ast" | bun -e '
        const die = (m) => { console.error("tooling reader: unexpected deed shape: " + m); process.exit(5); };
        let a; try { a = JSON.parse(require("fs").readFileSync(0, "utf8")); } catch (e) { die("not JSON"); }
        if (a.head !== "praxis-deed" || !Array.isArray(a.items)) die("not a praxis-deed");
        const t = a.items.filter((i) => i[0] === "clause" && i[1] === "tooling");
        if (t.length > 1) die("(tooling ...) appears more than once");
        let n = 0;
        for (const s of t.length ? t[0][2] : []) {
          if (s[0] !== "clause" || s[1] !== "set") die("(tooling) holds something other than (set ...)");
          const names = s[2].map((x) => (x[0] === "field" ? x[1] : "?")).sort().join(",");
          if (names !== "check,paths") die("(set) needs exactly :paths and :check, has: " + names);
          const chk = s[2].find((x) => x[1] === "check")[2];
          if (chk[0] !== "string") die(":check is not a string");
          if (!["shell", "js"].includes(chk[1])) die(":check \"" + chk[1] + "\" is not one of: shell, js");
          const ps = s[2].find((x) => x[1] === "paths")[2];
          if (ps[0] !== "list" || ps[1].length === 0 || ps[1].some((p) => p[0] !== "string")) die(":paths must be a non-empty list of strings");
          for (const p of ps[1]) {
            if (p[1] === "" || /^\//.test(p[1]) || /(^|\/)\.\.(\/|$)/.test(p[1])) die("path must be relative and inside the repository: " + p[1]);
            console.log(n + "\t" + chk[1] + "\t" + p[1]);
          }
          n++;
        }' 2>&1)"; then
        echo "FAIL: cannot read the provisioning deed's tooling clause:" >&2
        printf '%s\n' "$tooling_rows" | sed 's/^/      /' >&2
        exit 1
    fi
fi

# expand_glob GLOB — repo-relative regular files matching GLOB, skipping links and vendored directories.
# Run in the repository root. SHELL semantics, exactly: `*`, `?` and `[…]` never cross `/` and do not match a
# leading dot; a `**` path component matches zero or more directories (bash globstar). plasma's rule expands
# the same globs the same way, so its exclusion and this gate's checked set are the same files; a looser
# `*` would let `build/just/*.sh` scope out `build/just/sub/x.sh`, a file this gate never checks.
expand_glob() {
    ( shopt -s globstar nullglob
      # compgen -G expands the pattern itself under the shell options above, so it is never word-split here.
      while IFS= read -r f; do
          [[ -f "$f" && ! -L "$f" ]] || continue
          case "/$f/" in */.git/*|*/node_modules/*|*/target/*|*/vendor/*|*/third_party/*) continue ;; esac
          printf '%s\n' "$f"
      done < <(compgen -G "$1" || true) | sort )
}

# Expand every declared set now. tool_set_check[i], tool_set_files[i] (newline list), plus the union.
declare -A tool_set_check tool_set_files
tool_union=""
tool_problems=""
while IFS=$'\t' read -r idx chk path; do
    [[ -n "$idx" ]] || continue
    tool_set_check[$idx]="$chk"
    got="$(expand_glob "$path")"
    if [[ -z "$got" ]]; then
        tool_problems+="stale: (set :check \"$chk\") path \"$path\" matches no file"$'\n'
        continue
    fi
    tool_set_files[$idx]+="$got"$'\n'
    tool_union+="$got"$'\n'
done <<< "$tooling_rows"
tool_union="$(printf '%s' "$tool_union" | sed '/^$/d' | sort -u)"

# --- the root's exemption ------------------------------------------------------
exempt=0
if [ "$declared" = docs ]; then
    mapfile -t wspaths < <(printf '%s\n' "$wslist" | cut -f1 | sed '/^$/d')
    hits="$(code_anywhere . ${wspaths[@]+"${wspaths[@]}"} | sed 's#^\./##')"
    # Declared tooling is not product code: drop exactly the files a (tooling) set matches.
    if [[ -n "$tool_union" && -n "$hits" ]]; then hits="$(printf '%s\n' "$hits" | grep -vxF -f <(printf '%s\n' "$tool_union") || true)"; fi
    if [ "$langs" != docs ]; then
        echo "FAIL: contradiction: the deed declares :archetype \"docs\" but code languages were detected: ${langs}. Remove the \"docs\" declaration (set the real archetype) or wire the verbs; N/A is not exempt here." >&2
        rc=1
    elif [ -n "$hits" ]; then
        echo "FAIL: contradiction: the deed declares :archetype \"docs\" but code was found outside the engine's depth limits: $(printf '%s\n' "$hits" | head -8 | tr '\n' ' ')($(printf '%s\n' "$hits" | wc -l) file(s)). Remove the \"docs\" declaration (set the real archetype), declare the code as a (workspace …), or wire the verbs; N/A is not exempt here." >&2
        rc=1
    else
        exempt=1
    fi
fi

wsok=1
if ! wsmsg="$(check_workspaces)"; then
    echo "FAIL: declared workspaces are invalid:" >&2
    printf '%s\n' "$wsmsg" | sed 's/^/      /' >&2
    rc=1
    wsok=0
fi

# --- verbs ---------------------------------------------------------------------
# is_na VERB OUTPUT — does this verb's output say it ran nothing?
is_na() {
    local verb="$1" out="$2"
    if [ "$typed" -eq 1 ] && printf '%s\n' "$out" | grep -q '^PROVISION-RESULT '; then
        printf '%s\n' "$out" | grep -qE "^PROVISION-RESULT verb=${verb} outcome=na( |$)"
    else
        # No typed line to read (transitional engine, or a repo recipe that is not an engine
        # verb): the prose is the only evidence, and N/A prose is never ignored.
        printf '%s\n' "$out" | grep -q 'N/A for'
    fi
}

# gate VERB SCOPE EXEMPT CMD... — run one verb; fail on non-zero or on an unexempted N/A.
gate() {
    local verb="$1" scope="$2" ex="$3" out st
    shift 3
    out="$("$@" 2>&1)"; st=$?
    printf '%s\n' "$out"
    if [ "$st" -ne 0 ]; then
        echo "FAIL: '${verb}' exited ${st}${scope:+ (${scope})}" >&2
        rc=1
        return
    fi
    if is_na "$verb" "$out"; then
        if [ "$ex" -eq 1 ]; then
            echo "EXEMPT: '${verb}' N/A, ${scope:-repository} declared documentation-only (:archetype \"docs\") and no code language detected"
            exempt_n=$(( exempt_n + 1 ))
            return
        fi
        echo "FAIL: '${verb}' ran nothing${scope:+ (${scope})} — N/A for every detected language." >&2
        echo "      N/A is not a pass: wire the verb for this language, or drop" >&2
        echo "      it from the 'quality' recipe on purpose. (Only a repository or workspace that" >&2
        echo "      declares :archetype \"docs\" with no code present may be exempt.)" >&2
        rc=1
        return
    fi
    ran=$(( ran + 1 ))
}

for verb in fmt-check lint hygiene test; do
    echo ""
    echo "── ${verb} ──"
    gate "$verb" "" "$exempt" just "$verb"
done

if [ "$wsok" -eq 1 ]; then
    while IFS=$'\t' read -r w a; do
        [ -n "$w" ] || continue
        w="${w%/}"
        wex=0
        [ "$a" = docs ] && wex=1
        echo ""
        echo "══ workspace ${w} (:archetype \"${a}\") ══"
        for verb in fmt-check lint test; do
            echo ""
            echo "── ${w}: ${verb} ──"
            gate "$verb" "workspace ${w}" "$wex" env PROVISION_ROOT="${ROOT}/${w}" bash "$lib" lang-run "$verb"
        done
    done <<< "$wslist"
fi

# --- the tooling gate: part of quality, never skippable ------------------------------------
echo ""
echo "── tooling ──"
if [[ -z "$tooling_rows" ]]; then
    echo "no (tooling …) declared: nothing to check"
else
    tool_fail=0
    if [[ -n "$tool_problems" ]]; then
        printf '%s' "$tool_problems" | sed 's/^/FAIL: tooling /' >&2
        tool_fail=1
    fi
    tool_checked=0
    for idx in "${!tool_set_check[@]}"; do
        chk="${tool_set_check[$idx]}"
        [[ -n "${tool_set_files[$idx]:-}" ]] || continue
        case "$chk" in
            shell) command -v shellcheck >/dev/null 2>&1 || { echo "FAIL: tooling gate cannot run: shellcheck is not installed, and the gate is never skipped" >&2; tool_fail=1; continue; } ;;
        esac
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            case "$chk:$f" in
                shell:*.sh|js:*.js|js:*.mjs|js:*.cjs) ;;
                *) echo "FAIL: tooling file $f does not fit its set's :check \"$chk\" (shell wants *.sh; js wants *.js, *.mjs, *.cjs)" >&2; tool_fail=1; continue ;;
            esac
            tool_checked=$(( tool_checked + 1 ))
            case "$chk" in
                shell)
                    out="$(bash -n "$f" 2>&1)" || { echo "FAIL: tooling $f: bash -n:" >&2; printf '%s\n' "$out" | sed 's/^/      /' >&2; tool_fail=1; continue; }
                    out="$(shellcheck "$f" 2>&1)" || { echo "FAIL: tooling $f: shellcheck:" >&2; printf '%s\n' "$out" | sed 's/^/      /' >&2; tool_fail=1; continue; } ;;
                js)
                    out="$(bun build --no-bundle "$f" 2>&1 >/dev/null)" || { echo "FAIL: tooling $f: bun syntax check:" >&2; printf '%s\n' "$out" | sed 's/^/      /' >&2; tool_fail=1; continue; } ;;
            esac
        done <<< "${tool_set_files[$idx]}"
    done
    if [[ "$tool_fail" -eq 0 ]]; then
        echo "tooling: ${tool_checked} file(s) checked, all passed"
    else
        rc=1
    fi
fi

if [ "$rc" -eq 0 ]; then
    echo ""
    if [ "$exempt_n" -gt 0 ]; then
        echo "Quality gate passed: ${ran} verb(s) ran and passed; ${exempt_n} verb(s) EXEMPT (declared documentation-only, nothing to run)."
    else
        echo "All quality checks ran and passed."
    fi
fi
exit "$rc"
