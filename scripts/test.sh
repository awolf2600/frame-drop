#!/bin/zsh
# Tests the transfer code without a headset. With --live, tests against a plugged-in Steam Frame.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -o build/tests Sources/{CommandLog,SSH,Headsets,Pairing,FrameLink,HeadsetActions,TransferQueue,DropIcon,WindowFitter}.swift Tests/main.swift
if [[ "${1:-}" == "--live" ]]; then
  build/tests --live
else
  # The two sets don't share anything, so run them side by side.
  build/tests --pairing "$PWD/Tests/fake-headset.py" > build/pairing-tests.log 2>&1 & pairing=$!
  failed=0
  build/tests "$PWD/Tests/fake-ssh" || failed=1
  wait $pairing || failed=1
  cat build/pairing-tests.log
  exit $failed
fi
