#!/bin/zsh
# Publishes the version in build.sh, so the download button and Check for Updates give people that version.
# Commit and push first. Usage: scripts/release.sh "What changed in this version"
set -euo pipefail
cd "$(dirname "$0")/.."

notes="${1:?Say what changed in this version}"
version=$(sed -n 's/^VERSION="\(.*\)".*/\1/p' scripts/build.sh)

git fetch -q
[[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first."; exit 1; }
[[ "$(git rev-parse HEAD)" == "$(git rev-parse @{upstream})" ]] || { echo "Push your changes first."; exit 1; }

# If the key doesn't match the one in the app, nobody's copy would accept this version.
public=$(swift - "$HOME/.config/frame-drop/update-key" <<'SWIFT'
import CryptoKit
import Foundation
let seed = Data(base64Encoded: try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines))!
print(try Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey.rawRepresentation.base64EncodedString())
SWIFT
)
grep -qF "UPDATE_KEY=\"$public\"" scripts/build.sh || { echo "The update signing key doesn't match UPDATE_KEY in build.sh."; exit 1; }

scripts/build.sh --zip & build=$!
scripts/test.sh
wait $build
scripts/appcast.sh "$version" "https://github.com/awolf2600/usb2frame/releases/download/v$version/usb2frame.zip" "$notes"
gh release create "v$version" build/usb2frame.zip build/appcast.xml --target "$(git rev-parse HEAD)" --title "usb2frame $version" --notes "$notes"
gh workflow run site.yml  # so usb2frame.com shows the new version
