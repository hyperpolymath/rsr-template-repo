#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# SPDX-FileCopyrightText: 2026 Jonathan D.A. Jewell (hyperpolymath) <j.d.a.jewell@open.ac.uk>
#
# image-name.sh NAME
#
# Print NAME in lower case with "." and "_" mapped to "-", the form used for a
# container image name and a default service name
# (CoprocessorRuntime.jl -> coprocessorruntime-jl). Only the case and those two
# characters change; any other character is printed as given.
#
# One definition, used by build/just/repo-init.just (the default service name)
# and build/just/container.just (`image`). just evaluates `image` on every run
# of a recipe, so a missing script stops every recipe: there is no fallback.
#
# Exit: 0 printed; 2 usage error.
set -euo pipefail

[ "$#" -eq 1 ] || { echo "usage: image-name.sh NAME" >&2; exit 2; }

# tr, not the Bash 4 case-conversion expansion: macOS ships Bash 3.2.
lower="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
printf '%s\n' "${lower//[._]/-}"
