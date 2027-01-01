#!/bin/zsh
# Uses Bin as a person would: its self-test, then a simulated mouse on the real app (mouse.swift).
#   run.sh checks   the extension, the self-test, and adding from other apps with the keys
#   run.sh window   everything else a mouse does. Both at once, each on a Mac of its own, take half as long
# Only on GitHub's throwaway Macs: it fills the app's library, moves the mouse and opens other apps.
emulate -L zsh
setopt err_exit no_unset pipe_fail
[[ ${GITHUB_ACTIONS:-} == true ]] || { print -u2 'Only for GitHub: it takes over the mouse and the library.'; exit 2 }
bin=${0:A:h:h} part=${1:?checks or window}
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
# A Chromium browser, as Helium is, for the extension. It is fetched while the rest compiles.
( mkdir "$tmp/npm"; cd "$tmp/npm"; npm install --silent --no-save playwright@1.56 > /dev/null; npx playwright install chromium > /dev/null
  node -e 'console.log(require("playwright").chromium.executablePath())' > "$tmp/browser" ) & fetching=$!
xcrun swiftc $flags -target "arm64-apple-macos$MIN_MACOS" -module-cache-path "$tmp/cache-app" \
  -o "$app/Contents/MacOS/$EXECUTABLE" "$bin"/Sources/**/*.swift & building=$!
xcrun swiftc -parse-as-library -swift-version 5 -target "arm64-apple-macos$MIN_MACOS" -module-cache-path "$tmp/cache-mouse" \
  -o "$tmp/mouse" "$bin/tests/mouse.swift"
wait $building
wait $fetching
mkdir "$tmp/pages"; node "$bin/tests/pages/make.mjs" "$tmp/pages"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=x.com -addext 'subjectAltName=DNS:x.com' -keyout "$tmp/key" -out "$tmp/cert" 2> /dev/null
node "$bin/tests/pages/serve.mjs" "$tmp/pages" "$tmp/key" "$tmp/cert" & server=$!
codesign -s - --force "$app"

good=1
if [[ $part == checks ]]; then
print '== Extension'
NODE_PATH="$tmp/npm/node_modules" node "$bin/tests/page.mjs" > "$tmp/page.txt" 2>&1 & page=$!   # at the same time as the other
NODE_PATH="$tmp/npm/node_modules" node "$bin/tests/extension.mjs" || good=
wait $page || good=
cat "$tmp/page.txt"

print '== Self-test'
mkdir "$tmp/self"; cp -R "$bin/tests/stream" "$tmp/self/Stream"
"$app/Contents/MacOS/$EXECUTABLE" --selftest "$tmp/self" & self=$!
for _ in {1..440}; do [[ -f $tmp/self/result.txt ]] && break; sleep 0.5; done
kill $self 2> /dev/null || true
[[ -f $tmp/self/result.txt ]] || { print 'FAIL  the self-test never finished'; exit 1 }
cat "$tmp/self/result.txt"; print
tail -1 "$tmp/self/result.txt" | grep -q '^ALL PASS' || good=

fi

defaults write $IDENTIFIER ToldAboutCapture -bool YES
defaults write $IDENTIFIER 'NSWindow Frame Items' '0 63 900 674 0 0 1024 738 '   # with the sidebar closed, four tiles beside each other
# GitHub's Macs skip animations. Here one is to be seen.
defaults write com.apple.universalaccess reduceMotion -bool false || sudo -n defaults write /Users/$USER/Library/Preferences/com.apple.universalaccess reduceMotion -bool false || true
defaults write com.apple.Accessibility ReduceMotionEnabled -int 0 || true
# Nor do they have glass.
defaults write com.apple.universalaccess reduceTransparency -bool false || sudo -n defaults write /Users/$USER/Library/Preferences/com.apple.universalaccess reduceTransparency -bool false || true
print "Reduce Motion: $(osascript -l JavaScript -e 'ObjC.import("AppKit"); $.NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion' 2>&1)"
mouse=( "$tmp/mouse" "$app" "$HOME/Library/Application Support/$IDENTIFIER" "$(<$tmp/browser)" "$bin/extension" "$tmp" )
if [[ $part == checks ]]; then
  print '== The keys without Accessibility'
  $mouse blocked || good=
  pkill -x $EXECUTABLE || true
  for _ in {1..50}; do pgrep -x $EXECUTABLE > /dev/null || break; sleep 0.1; done
fi

# As the owner does in System Settings: the app may read what is selected in others. These Macs let their own list be changed.
sudo -n sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier) values ('kTCCServiceAccessibility', '$IDENTIFIER', 0, 2, 4, 1, 'UNUSED')" || print 'Accessibility could not be turned on'
# And see the screen. macOS asks again every month; here it was asked just now.
sudo -n sqlite3 '/Library/Application Support/com.apple.TCC/TCC.db' "insert or replace into access (service, client, client_type, auth_value, auth_reason, auth_version, indirect_object_identifier) values ('kTCCServiceScreenCapture', '$IDENTIFIER', 0, 2, 4, 1, 'UNUSED')" || print 'Screen Recording could not be turned on'
approvals="$HOME/Library/Group Containers/group.com.apple.replayd/ScreenCaptureApprovals.plist"
mkdir -p "${approvals:h}"; [[ -f $approvals ]] || plutil -create xml1 "$approvals"
for name in "$IDENTIFIER" "$app/Contents/MacOS/$EXECUTABLE"; do
  /usr/libexec/PlistBuddy -c "Add ':$name' dict" -c "Add ':$name:kScreenCaptureApprovalLastAlerted' date 'Fri Jan 01 00:00:00 UTC 2038'" -c "Add ':$name:kScreenCaptureApprovalLastUsed' date 'Fri Jan 01 00:00:00 UTC 2038'" "$approvals" > /dev/null || true
done
killall -9 replayd 2> /dev/null || true
print "== Mouse, $part"
if [[ $part == checks ]]; then $mouse panel || good=; else $mouse window || good=; fi
[[ -n $good ]]
