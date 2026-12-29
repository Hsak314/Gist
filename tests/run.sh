#!/bin/zsh
# Uses Bin as a person would: its self-test, then a simulated mouse on the real app (mouse.swift).
# Only on GitHub's throwaway Macs: it fills the app's library, moves the mouse and opens other apps.
emulate -L zsh
setopt err_exit no_unset pipe_fail
[[ ${GITHUB_ACTIONS:-} == true ]] || { print -u2 'Only for GitHub: it takes over the mouse and the library.'; exit 2 }
bin=${0:A:h:h}
# As in the signed build, except for optimizing.
APP_NAME=Gist EXECUTABLE=Gist IDENTIFIER=local.gist.mac MIN_MACOS=27.0
flags=( -parse-as-library -swift-version 5 -module-name Gist -Onone )
for f in AppKit SwiftUI SwiftData ApplicationServices CoreGraphics ImageIO ScreenCaptureKit Carbon ServiceManagement WebKit EventKit; do
  flags+=( -framework $f )
done
tmp=$(mktemp -d); app=$tmp/$APP_NAME.app
trap 'pkill -x $EXECUTABLE || true; rm -rf "$tmp"' EXIT

mkdir -p "$app/Contents/MacOS"
cp "$bin/Info.plist" "$app/Contents/Info.plist"
for pair in "CFBundleExecutable $EXECUTABLE" "CFBundleIdentifier $IDENTIFIER"; do
  plutil -replace ${pair% *} -string ${pair#* } "$app/Contents/Info.plist"
done
xcrun swiftc $flags -target "arm64-apple-macos$MIN_MACOS" -module-cache-path "$tmp/cache-app" \
  -o "$app/Contents/MacOS/$EXECUTABLE" "$bin"/Sources/**/*.swift & building=$!
xcrun swiftc -parse-as-library -swift-version 5 -target "arm64-apple-macos$MIN_MACOS" -module-cache-path "$tmp/cache-mouse" \
  -o "$tmp/mouse" "$bin/tests/mouse.swift"
wait $building
codesign -s - --force "$app"

print '== Self-test'
mkdir "$tmp/self"
"$app/Contents/MacOS/$EXECUTABLE" --selftest "$tmp/self" & self=$!
for _ in {1..120}; do [[ -f $tmp/self/result.txt ]] && break; sleep 0.5; done
kill $self 2> /dev/null || true
[[ -f $tmp/self/result.txt ]] || { print 'FAIL  the self-test never finished'; exit 1 }
cat "$tmp/self/result.txt"; print
good=1; tail -1 "$tmp/self/result.txt" | grep -q '^ALL PASS' || good=

print '== Mouse'
"$tmp/mouse" "$app" "$HOME/Library/Application Support/$IDENTIFIER" || good=
[[ -n $good ]]
