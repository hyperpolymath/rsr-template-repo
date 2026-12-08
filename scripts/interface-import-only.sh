#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# A child with an explicit FFI capability and no exported ABI uses its own
# Zig build manifest. Preset and legacy profiles retain the scaffold checks.
set -eu
repo=${1:?usage: interface-import-only.sh REPO}
reader="$(dirname "${BASH_SOURCE[0]}")/deed-field.sh"
[ ! -d "$repo/archetypes" ] || exit 1
deed=$(bash "$reader" --find "$repo")
if bash "$reader" "$deed" rsr-profile preset >/dev/null; then exit 1; fi
capabilities=$(bash "$reader" --list "$deed" rsr-profile capabilities)
added=$(bash "$reader" --list "$deed" rsr-profile add || true)
removed=$(bash "$reader" --list "$deed" rsr-profile remove || true)
grep -Fxq ffi <<<"$capabilities"
if grep -Fxq ffi <<<"$removed" || grep -Fxq abi <<<"$capabilities"$'\n'"$added"; then
    exit 1
fi
