#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# repo-init and chain-mint write (variant (paths)) lists on one line; a mint
# that adds many files overran the deed's 998-octet line limit. The wrapper
# must hold the limit, keep every entry, and never break inside a string.
set -euo pipefail
repo=$(git rev-parse --show-toplevel)
W="$repo/scripts/deed-wrap-lines.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT

# Both writers must route their output through the wrapper (wire first).
grep -q 'deed-wrap-lines.sh' "$repo/build/just/repo-init.just" || { echo "FAIL: repo-init does not wrap" >&2; exit 1; }
grep -q 'deed-wrap-lines.sh' "$repo/scripts/chain-mint.sh" || { echo "FAIL: chain-mint does not wrap" >&2; exit 1; }

# Negative control: the unwrapped fixture really is over the limit.
{
  echo '(repo-deed'; echo '  (variant'; echo '    (paths'
  printf '      :added ('
  for i in $(seq 1 120); do printf '"docs/a path with spaces/file-%03d-padding-padding.adoc" ' "$i"; done
  echo '"last\"quoted entry")'
  echo '      :removed ())))'
} > "$T/in.deed"
max_in=$(LC_ALL=C awk '{ if (length($0) > m) m = length($0) } END { print m }' "$T/in.deed")
[ "$max_in" -gt 998 ] || { echo "FAIL: fixture not over the limit ($max_in)" >&2; exit 1; }

bash "$W" < "$T/in.deed" > "$T/out.deed"
max_out=$(LC_ALL=C awk '{ if (length($0) > m) m = length($0) } END { print m }' "$T/out.deed")
[ "$max_out" -le 998 ] || { echo "FAIL: wrapped line still $max_out octets" >&2; exit 1; }

# Positive: all entries survive in order, and joining the wrap yields the original.
norm() { tr '\n' ' ' < "$1" | sed -E 's/ +/ /g'; }
[ "$(norm "$T/in.deed")" = "$(norm "$T/out.deed")" ] || { echo "FAIL: content changed by wrapping" >&2; exit 1; }
[ "$(grep -o 'file-[0-9][0-9][0-9]' "$T/out.deed" | wc -l)" -eq 120 ] || { echo "FAIL: entries lost" >&2; exit 1; }
# No break inside a string: every line has an even count of unescaped quotes.
bad=$(sed 's/\\"//g' "$T/out.deed" | awk '{ n = gsub(/"/, "\""); if (n % 2) print NR }')
[ -z "$bad" ] || { echo "FAIL: a break landed inside a string (lines: $bad)" >&2; exit 1; }
# Short deeds pass through byte-for-byte; the wrap is idempotent.
printf '(repo-deed\n  (variant (paths :added ("a b"))))\n' > "$T/short.deed"
cmp "$T/short.deed" <(bash "$W" < "$T/short.deed")
cmp "$T/out.deed" <(bash "$W" < "$T/out.deed")
echo "PASS: deed_wrap_lines"
