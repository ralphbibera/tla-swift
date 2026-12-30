#!/bin/sh
set -eu

REPO="ralphbibera/tla-swift"
INSTALL_DIR="${TLA_INSTALL_DIR:-$HOME/.local/bin}"

os=$(uname -s)
arch=$(uname -m)

case "$os/$arch" in
  Darwin/arm64)
    asset="tla-swift-macos-arm64"
    ;;
  Linux/x86_64|Linux/amd64)
    asset="tla-swift-linux-x86_64"
    ;;
  Linux/arm64|Linux/aarch64)
    asset="tla-swift-linux-arm64"
    ;;
  *)
    echo "Unsupported platform: $os $arch." >&2
    echo "Build from source instead: git clone https://github.com/$REPO && cd tla-swift && swift build -c release" >&2
    exit 1
    ;;
esac

if [ -n "${TLA_VERSION:-}" ]; then
  case "$TLA_VERSION" in
    v*) tag="$TLA_VERSION" ;;
    *) tag="v$TLA_VERSION" ;;
  esac
  base_url="https://github.com/$REPO/releases/download/$tag"
else
  base_url="https://github.com/$REPO/releases/latest/download"
fi

archive="$asset.tar.gz"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

echo "Downloading $archive..."
curl -fsSL "$base_url/$archive" -o "$tmp/$archive"
curl -fsSL "$base_url/SHA256SUMS" -o "$tmp/SHA256SUMS"

expected=$(awk -v file="$archive" '$2 == file || $2 == ("*" file) { print $1; exit }' "$tmp/SHA256SUMS")
if [ -z "$expected" ]; then
  echo "Checksum entry for $archive not found in SHA256SUMS." >&2
  exit 1
fi

if command -v sha256sum >/dev/null 2>&1; then
  actual=$(sha256sum "$tmp/$archive" | awk '{ print $1 }')
elif command -v shasum >/dev/null 2>&1; then
  actual=$(shasum -a 256 "$tmp/$archive" | awk '{ print $1 }')
else
  echo "Neither sha256sum nor shasum is available to verify the download." >&2
  exit 1
fi

if [ "$actual" != "$expected" ]; then
  echo "Checksum mismatch for $archive (expected $expected, got $actual)." >&2
  exit 1
fi

tar -xzf "$tmp/$archive" -C "$tmp"
mkdir -p "$INSTALL_DIR"
install_path="$INSTALL_DIR/tla"
cp "$tmp/$asset/tla" "$install_path"
chmod +x "$install_path"

echo "Installed tla to $install_path"
case ":$PATH:" in
  *":$INSTALL_DIR:"*) ;;
  *)
    echo "Add $INSTALL_DIR to your PATH to run 'tla' directly:"
    echo "  export PATH=\"$INSTALL_DIR:\$PATH\""
    ;;
esac
