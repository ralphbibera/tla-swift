#!/usr/bin/env bash
set -euo pipefail

REVISION=b91fb6c46c39895841cc29eafedc3661ef09628b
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
  git init --quiet "$checkout"
  git -C "$checkout" fetch --quiet --depth 1 https://github.com/tlaplus/tlapm.git "$REVISION"
  git -C "$checkout" checkout --quiet FETCH_HEAD
  cd "$checkout"
  eval "$(opam env)"
  make opam-deps
  make opam-deps-opt
  built=0
  for attempt in 1 2 3 4 5; do
    if make clean && make; then
      built=1
      break
    fi
  done
  if [[ $built != 1 ]]; then
    exit 1
  fi
  rm -rf "$TLAPM_DIRECTORY"
  mkdir -p "$(dirname "$TLAPM_DIRECTORY")"
  dune install --relocatable --prefix _build/tlapm
  mv _build/tlapm "$TLAPM_DIRECTORY"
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
