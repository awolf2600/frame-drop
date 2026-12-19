#!/bin/zsh
# Publishes the version in build.sh, so the README's download button gives people that version.
# Commit and push first. Usage: scripts/release.sh "What changed in this version"
set -euo pipefail
cd "$(dirname "$0")/.."

notes="${1:?Say what changed in this version}"
version=$(sed -n 's/^VERSION="\(.*\)".*/\1/p' scripts/build.sh)

git fetch -q
[[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first."; exit 1; }
[[ "$(git rev-parse HEAD)" == "$(git rev-parse @{upstream})" ]] || { echo "Push your changes first."; exit 1; }

scripts/build.sh --zip & build=$!
scripts/test.sh
wait $build
gh release create "v$version" build/Frame-Drop.zip --target "$(git rev-parse HEAD)" --title "Frame Drop $version" --notes "$notes"
