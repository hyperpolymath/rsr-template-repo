#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Success means the entire interface scaffold is absent by declared design.
set -eu
repo=${1:?usage: interface-pruned.sh REPO}
script_dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
[[ ! -d "$repo/archetypes" && ! -e "$repo/src/interface" && ! -L "$repo/src/interface" ]] || exit 1
deed=$(bash "$script_dir/deed-field.sh" --find "$repo")
removed=$(bash "$script_dir/deed-field.sh" --list "$deed" variant/paths removed)
grep -Exq 'src/interface/?' <<< "$removed"
