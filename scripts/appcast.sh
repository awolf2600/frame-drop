#!/bin/zsh
# Signs build/Frame-Drop.zip and writes build/appcast.xml, the signed list that Check for Updates reads.
# Usage: scripts/appcast.sh <version> <address of the zip> <what changed>
set -euo pipefail
cd "$(dirname "$0")/.."

version="$1" address="$2" notes="$3"
key="${UPDATE_KEY:-$HOME/.config/frame-drop/update-key}"
sign=build/sparkle/bin/sign_update
[[ -f "$key" ]] || { echo "The update signing key isn't at $key."; exit 1; }
[[ "$notes" != *"]]>"* ]] || { echo "The notes can't contain ]]>."; exit 1; }

signature=$("$sign" --ed-key-file "$key" build/Frame-Drop.zip)  # like: sparkle:edSignature="…" length="…"
cat > build/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Frame Drop</title>
    <item>
      <title>Version $version</title>
      <pubDate>$(LC_ALL=C date "+%a, %d %b %Y %H:%M:%S %z")</pubDate>
      <sparkle:version>$version</sparkle:version>
      <sparkle:shortVersionString>$version</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <description sparkle:format="markdown"><![CDATA[$notes]]></description>
      <enclosure url="$address" $signature type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML
"$sign" --ed-key-file "$key" build/appcast.xml > /dev/null
