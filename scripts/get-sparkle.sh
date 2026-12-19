#!/bin/zsh
# Downloads Sparkle, which handles Check for Updates, into build/. Does nothing if it's already there.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="2.11.0"
CHECKSUM="34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e"

[[ "$(cat build/sparkle/version 2>/dev/null)" == "$VERSION" ]] && exit 0
rm -rf build/sparkle build/sparkle.tar.xz
mkdir -p build/sparkle
curl -fsSL -o build/sparkle.tar.xz "https://github.com/sparkle-project/Sparkle/releases/download/$VERSION/Sparkle-$VERSION.tar.xz"
echo "$CHECKSUM  build/sparkle.tar.xz" | shasum -a 256 -c - > /dev/null || { echo "Sparkle's download doesn't match its checksum."; exit 1; }
tar -xJf build/sparkle.tar.xz -C build/sparkle
rm build/sparkle.tar.xz
echo "$VERSION" > build/sparkle/version
