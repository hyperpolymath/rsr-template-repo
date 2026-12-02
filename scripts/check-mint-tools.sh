#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# check-mint-tools.sh — refuse a mint BEFORE it writes anything when a tool the
# mint needs later is missing.
#
# `just repo-init` rewrites the tree first (archetype overlay, prune, the
# placeholder sed pass) and only then reaches these tools:
#   * a KYAML-capable mikefarah yq, for scripts/format-container-kyaml.sh;
#   * nickel, for .machine_readable/arrival-pack/generate.sh (`nickel export`).
#   * bun and jq (and curl, or CI_GATE_DEED_LINT) for the CI-gate profile the mint
#     emits at its end (scripts/ci-gate-drift.sh emit).
# Without this check a missing tool stopped the mint after 100+ files were
# already rewritten. This reads and writes nothing.
#
# Which tools are demanded follows which steps are REACHED, not the mint kind.
# Archetype and chain mints reach the same two steps as a plain mint (the
# formatter is called unconditionally; the arrival pack is regenerated whenever
# generate.sh exists), so no mint kind is exempt. A tool is demanded only when
# its step can run: the formatter's own --preflight exits 0 when the tree has
# no container configs, and nickel is demanded only if generate.sh is present.
#
# Required versions are reported from the repo's own pins, never hard-coded
# here: mise.toml (when it names a concrete version), else the pin the CI
# install step / devcontainer uses. mise.toml provides yq ("latest"); it does
# not provide nickel, which CI and the devcontainer install by pinned release.
#
# A third tool is `just` itself, checked FIRST and against a minimum read from
# the repo's own contract: the `# requires: just >= X` line in
# build/just/provision.just (module recipes the root Justfile depends on:
# `build: provision::build`). An older just (Ubuntu's apt ships 1.21) cannot
# even PARSE the Justfile: `just repo-init` dies with "Expected '&&', comment,
# ... but found '::'" at Justfile:102 before any recipe, this script included,
# can run. So when the Justfile cannot be loaded, run this script directly as
# the first step: `bash scripts/check-mint-tools.sh` (README, "Quick start").
# The measured floor is 1.42.0: 1.40 fails at that line, as does 1.21.
#
# Usage: check-mint-tools.sh [REPO_ROOT]
# Exit:  0 every needed tool is present; 1 one or more are missing (all listed).
set -uo pipefail

ROOT="${1:-.}"
cd "$ROOT" || { echo "error: cannot enter $ROOT" >&2; exit 1; }

# pin NAME FALLBACK_FILE FALLBACK_REGEX — a concrete mise.toml version wins;
# otherwise the first capture of FALLBACK_REGEX in FALLBACK_FILE; else "".
pin() {
    local name="$1" file="$2" re="$3" v=""
    if [ -f mise.toml ]; then
        v="$(sed -n -E "s/^${name}[[:space:]]*=[[:space:]]*\"([0-9][^\"]*)\".*/\1/p" mise.toml | head -1)"
    fi
    if [ -z "$v" ] && [ -f "$file" ]; then
        v="$(sed -n -E "s/.*${re}.*/\1/p" "$file" | head -1)"
    fi
    printf '%s' "$v"
}

missing=()

# (0) just: parse-level floor, read from the contract that sets it.
JUST_MIN="$(sed -n -E 's/^#[[:space:]]*requires:[[:space:]]*just[[:space:]]*>=[[:space:]]*([0-9]+(\.[0-9]+)*).*/\1/p' build/just/provision.just 2>/dev/null | head -1)"
JUST_MIN="${JUST_MIN:-1.42.0}"
# ver_ge A B — dotted-numeric A >= B, in bash (sort -V is not on every userland).
ver_ge() {
    local -a a b; local i x y
    IFS=. read -ra a <<<"$1"; IFS=. read -ra b <<<"$2"
    for i in 0 1 2 3; do
        x="${a[i]:-0}"; y="${b[i]:-0}"
        x="${x//[!0-9]/}"; y="${y//[!0-9]/}"
        [ "${x:-0}" -gt "${y:-0}" ] && return 0
        [ "${x:-0}" -lt "${y:-0}" ] && return 1
    done
    return 0
}
if ! command -v just >/dev/null 2>&1; then
    missing+=("just: not found on PATH; version >= ${JUST_MIN} is required (build/just/provision.just). Install it from https://just.systems/ or with mise (mise.toml: just) — your distro package may be too old")
else
    JUST_HAVE="$(just --version 2>/dev/null | sed -n -E 's/^just[[:space:]]+([0-9][0-9.]*).*/\1/p' | head -1)"
    if [ -z "$JUST_HAVE" ]; then
        missing+=("just: could not read a version from \`just --version\`; version >= ${JUST_MIN} is required (build/just/provision.just)")
    elif ! ver_ge "$JUST_HAVE" "$JUST_MIN"; then
        missing+=("just: version ${JUST_HAVE} is too old; version >= ${JUST_MIN} is required. Older just cannot parse the Justfile (\`build: provision::build\`, line 102: module recipes as dependencies) and fails there with a bare parse error. Install a current just from https://just.systems/ or with mise (mise.toml: just), not the distro package")
    fi
fi

# (a) yq: the formatter's own preflight is the single definition of "capable".
if [ -f scripts/format-container-kyaml.sh ]; then
    if ! bash scripts/format-container-kyaml.sh --preflight . >/dev/null 2>&1; then
        v="$(pin yq .github/workflows/estate-rules.yml 'mikefarah\/yq\/releases\/download\/v([0-9.]+)\/')"
        missing+=("yq: a KYAML-capable mikefarah yq (>= ${v:-4.53.3}) is required for scripts/format-container-kyaml.sh; provided by mise (mise.toml: yq) — run 'mise install'")
    fi
fi

# (b) nickel: only when the arrival pack will be regenerated.
if [ -f .machine_readable/arrival-pack/generate.sh ]; then
    if ! command -v nickel >/dev/null 2>&1 || ! nickel --version >/dev/null 2>&1; then
        v="$(pin nickel .devcontainer/Containerfile 'ARG NICKEL_VERSION=([0-9.]+)')"
        missing+=("nickel: required by .machine_readable/arrival-pack/generate.sh (\`nickel export\`); pinned version ${v:-unknown}. mise.toml does not provide it: install the pinned Nickel release (see .devcontainer/Containerfile and the 'Install verified Nickel' step in .github/workflows/estate-rules.yml)")
    fi
fi

# (c) the CI-gate profile the mint emits (scripts/ci-gate-drift.sh emit): bun
# runs deed_lint.js, jq validates the file, curl fetches the pinned deed_lint.js
# unless CI_GATE_DEED_LINT names a local one (an offline mint).
if [ -f scripts/ci-gate-drift.sh ]; then
    for t in bun jq; do
        if ! command -v "$t" >/dev/null 2>&1; then
            missing+=("$t: required to emit the CI-gate profile (scripts/ci-gate-drift.sh emit, .github/workflows/README.adoc); install it (Bun: see the 'Install verified Bun' step in .github/workflows/estate-rules.yml); mise.toml does not provide it")
        fi
    done
    if [ -z "${CI_GATE_DEED_LINT:-}" ] && ! command -v curl >/dev/null 2>&1; then
        missing+=("curl: required to fetch the pinned deed_lint.js for the CI-gate profile; or set CI_GATE_DEED_LINT to a local deed_lint.js")
    fi
fi

if [ "${#missing[@]}" -gt 0 ]; then
    echo "ERROR: mint aborted before writing anything — missing tool(s):" >&2
    for m in "${missing[@]}"; do echo "  - $m" >&2; done
    exit 1
fi
exit 0
