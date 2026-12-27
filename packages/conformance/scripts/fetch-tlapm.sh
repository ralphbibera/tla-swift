#!/usr/bin/env bash
set -euo pipefail

REVISION=b02ff33
TLAPS_URL="https://github.com/tlaplus/tlapm/releases/download/1.6.0-pre/tlapm-1.6.0-pre-x86_64-linux-gnu.tar.gz"
Z3_VERSION="Z3 version 5.3.2"

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
TLAPM_DIRECTORY=${TLAPM_DIRECTORY:-"$ROOT/packages/conformance/.oracles/tlapm"}
TLAPM_BINARY="$TLAPM_DIRECTORY/bin/tlapm"
TLAPM_BACKENDS="$TLAPM_DIRECTORY/lib/tlapm/backends/bin"

version() {
  "$1" --version 2>/dev/null || true
}

if ! command -v z3 >/dev/null || [[ "$(z3 --version)" != "$Z3_VERSION"* ]]; then
  echo "Put $Z3_VERSION on PATH as z3 first" >&2
  exit 1
fi

if [[ "$(version "$TLAPM_BINARY")" != "${REVISION:0:7}" ]]; then
  checkout=$(mktemp -d)
  trap 'rm -rf "$checkout"' EXIT
  curl -fsSL --retry 5 --retry-all-errors -o "$checkout/tlaps.tar.gz" "$TLAPS_URL"
  tar -xzf "$checkout/tlaps.tar.gz" -C "$checkout"
  rm -rf "$TLAPM_DIRECTORY"
  mkdir -p "$(dirname "$TLAPM_DIRECTORY")"
  mv "$checkout/tlapm" "$TLAPM_DIRECTORY"
  rm -rf "$checkout"
  trap - EXIT
fi

z3path=$(command -v z3)
z3link="$TLAPM_BACKENDS/z3"
if [[ ! -L "$z3link" || "$(readlink "$z3link")" != "$z3path" ]]; then
  rm -f "$z3link"
  ln -s "$z3path" "$z3link"
fi

echo "tlapm $(version "$TLAPM_BINARY") is in $TLAPM_DIRECTORY, with $z3path"
