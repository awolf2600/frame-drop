#!/bin/zsh
# Records the animations and pictures in docs/ by running Frame Drop's windows against a stand-in headset.
# Needs img2webp: brew install webp
set -euo pipefail
cd "$(dirname "$0")/.."
command -v img2webp > /dev/null || { echo "This needs img2webp. Install it with: brew install webp"; exit 1; }

work=build/screenshots
rm -rf $work
mkdir -p $work/src
cp Sources/*.swift $work/src/
rm $work/src/{App,Updates,Settings}.swift  # screenshots.swift starts things up instead, and doesn't need Sparkle or Settings

# The stand-in headset's folders, battery and free space are filled in directly, and the Commands picture
# shows normal paths instead of this folder's, so a few values that only the app sets are opened up.
sed -i '' -E 's/@Published private\(set\) var (state|home|folders|battery)([ :])/@Published var \1\2/' $work/src/FrameLink.swift
sed -i '' 's/@Published private(set) var entries/@Published var entries/' $work/src/CommandLog.swift
if [[ $(grep -cE '^    @Published var (state|home|folders|battery)[ :]' $work/src/FrameLink.swift) != 4 ]] ||
   ! grep -q '@Published var entries' $work/src/CommandLog.swift; then
  echo "scripts/make-screenshots.sh needs updating: the code it opens up has changed."
  exit 1
fi

swiftc -swift-version 5 -parse-as-library -o $work/screenshots $work/src/*.swift scripts/screenshots.swift
$work/screenshots "$PWD/$work" "$PWD/Tests/fake-ssh" "$PWD/docs"
echo "Compressing the animations"
for list in $work/*.args; do
  img2webp $list > /dev/null &
done
wait
ls -l docs/*.webp docs/commands-*.png
