#!/bin/zsh
tmp=$(mktemp -d)
xcrun swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos27.0 -o $tmp/scrub ${0:A:h}/scrub.swift && $tmp/scrub $tmp ${0:A:h}/sparse.mp4
exit 1
