#!/bin/bash
# Print "<version> <tar.gz url> <sha256>" of the newest stable Ruby release that
# matches the given version or prefix, from the release index of ruby-lang.org:
#   scripts/appimage/resolve_ruby.sh          # newest 3.x.y (the default: 3)
#   scripts/appimage/resolve_ruby.sh 3.4      # newest 3.4.y
#   scripts/appimage/resolve_ruby.sh 3.4.9    # exactly 3.4.9 (with its checksum)
# Previews and release candidates (3.5.0-preview1, ...) are never chosen.
# Exits 1 when the index can't be read or nothing matches.
set -euo pipefail
PREFIX="${1:-3}"
INDEX_URL=https://cache.ruby-lang.org/pub/ruby/index.txt

if command -v wget >/dev/null; then
  index=$(wget -qO- "$INDEX_URL") || { echo "cannot read $INDEX_URL" >&2; exit 1; }
else
  index=$(curl -fsSL "$INDEX_URL") || { echo "cannot read $INDEX_URL" >&2; exit 1; }
fi

# Columns: name url sha1 sha256 sha512
line=$(printf '%s\n' "$index" | awk -F'\t' -v p="$PREFIX" '
  $1 ~ /^ruby-[0-9]+\.[0-9]+\.[0-9]+$/ && $2 ~ /\.tar\.gz$/ {
    v = substr($1, 6)
    if (v == p || index(v, p ".") == 1) print v " " $2 " " $4
  }' | sort -V -k1,1 | tail -1)

if [ -z "$line" ]; then
  echo "no Ruby release matches '$PREFIX'" >&2
  exit 1
fi
echo "$line"
