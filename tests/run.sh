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
trap 'pkill -x $EXECUTABLE || true; kill ${server:-} 2> /dev/null || true; rm -rf "$tmp"' EXIT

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

# A Chromium browser, as Helium is, for the extension.
( mkdir "$tmp/npm"; cd "$tmp/npm"; npm install --silent --no-save playwright@1.56 > /dev/null; npx playwright install chromium > /dev/null
  node -e 'console.log(require("playwright").chromium.executablePath())' > "$tmp/browser" )
mkdir "$tmp/pages"; node "$bin/tests/pages/make.mjs" "$tmp/pages"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=x.com -addext 'subjectAltName=DNS:x.com' -keyout "$tmp/key" -out "$tmp/cert" 2> /dev/null
node "$bin/tests/pages/serve.mjs" "$tmp/pages" "$tmp/key" "$tmp/cert" & server=$!
codesign -s - --force "$app"

good=1
print '== Extension'
NODE_PATH="$tmp/npm/node_modules" node "$bin/tests/extension.mjs" || good=

print '== Self-test'
mkdir "$tmp/self"; cp -R "$bin/tests/stream" "$tmp/self/Stream"
"$app/Contents/MacOS/$EXECUTABLE" --selftest "$tmp/self" & self=$!
for _ in {1..120}; do [[ -f $tmp/self/result.txt ]] && break; sleep 0.5; done
kill $self 2> /dev/null || true
[[ -f $tmp/self/result.txt ]] || { print 'FAIL  the self-test never finished'; exit 1 }
cat "$tmp/self/result.txt"; print; for p in hovering saving post; do print "SHOT self-$p"; sips -s format jpeg -Z 1100 "$tmp/self/window-$p.png" --out "$tmp/$p.jpg" > /dev/null; base64 -b 76 -i "$tmp/$p.jpg"; print ENDSHOT; done
tail -1 "$tmp/self/result.txt" | grep -q '^ALL PASS' || good=

print '== Mouse'
"$tmp/mouse" "$app" "$HOME/Library/Application Support/$IDENTIFIER" "$(<$tmp/browser)" "$bin/extension" "$tmp" || good=
print "good: $good"

exit 1   # trial: never for main
