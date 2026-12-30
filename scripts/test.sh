#!/bin/zsh
set -euo pipefail
cd "${0:A:h}/.."; mkdir -p build
swiftc -swift-version 5 Sources/{HotkeyState,Segmenter,Vocabulary}.swift Tests/logic/main.swift -o build/test-logic &
swiftc -swift-version 5 -suppress-warnings Sources/Downloader.swift Tests/download/main.swift -o build/test-download &
wait
build/test-logic
rm -f build/server.txt
python3 Tests/download/server.py > build/server.txt & P=$!; trap 'kill $P' EXIT
while [[ ! -s build/server.txt ]]; do sleep 0.1; done
build/test-download $(<build/server.txt)
