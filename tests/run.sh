#!/bin/zsh
# Uses Bin as a person would: its self-test, then a simulated mouse on the real app (mouse.swift).
# Only on GitHub's throwaway Macs: it fills the app's library, moves the mouse and opens other apps.
emulate -L zsh
setopt err_exit no_unset pipe_fail
[[ ${GITHUB_ACTIONS:-} == true ]] || { print -u2 'Only for GitHub: it takes over the mouse and the library.'; exit 2 }
bin=${0:A:h:h}
# As in the signed build, except for optimizing.
APP_NAME=Gist EXECUTABLE=Gist IDENTIFIER=local.gist.mac MIN_MACOS=26.0
flags=( -parse-as-library -swift-version 5 -module-name Gist -Onone )
for f in AppKit SwiftUI SwiftData ApplicationServices CoreGraphics ImageIO ScreenCaptureKit Carbon ServiceManagement WebKit EventKit; do
  flags+=( -framework $f )
done
tmp=$(mktemp -d); app=$tmp/$APP_NAME.app
trap 'pkill -x $EXECUTABLE || true; kill ${server:-} 2> /dev/null || true; rm -rf "$tmp"' EXIT

xcrun swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos$MIN_MACOS -o $tmp/lag $bin/tests/lag.swift
# A Chromium browser, as Helium is, for the extension.
( mkdir "$tmp/npm"; cd "$tmp/npm"; npm install --silent --no-save playwright@1.56 > /dev/null; npx playwright install chromium > /dev/null
  node -e 'console.log(require("playwright").chromium.executablePath())' > "$tmp/browser" )
mkdir "$tmp/pages"; node "$bin/tests/pages/make.mjs" "$tmp/pages"
openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj /CN=x.com -addext 'subjectAltName=DNS:x.com' -keyout "$tmp/key" -out "$tmp/cert" 2> /dev/null
node "$bin/tests/pages/serve.mjs" "$tmp/pages" "$tmp/key" "$tmp/cert" & server=$!
cp $tmp/pages/x-late.html $tmp/pages/x.html; cp $tmp/pages/TweetDetail-late.json $tmp/pages/TweetDetail.json
print -r -- '<div id=plain draggable=true style="position:fixed;right:0;top:12%;transform:translateY(-50%);padding:20px 6px;background:#555;color:#fff">Plain</div><script>document.getElementById("plain").addEventListener("dragstart",e=>{e.dataTransfer.setData("text/uri-list","https://x.com/a");e.dataTransfer.setData("text/plain","https://x.com/a");e.dataTransfer.effectAllowed="copyLink"})</script>' >> $tmp/pages/x.html
if [[ ${WHICH:-} == helium ]]; then
  url=$(gh api repos/imputnet/helium-macos/releases/latest --jq '[.assets[]|select(.name|test("arm64.*dmg$"))][0].browser_download_url'); print $url
  curl -sSfL -o $tmp/h.dmg $url; hdiutil attach -quiet -nobrowse -mountpoint $tmp/h $tmp/h.dmg; cp -R $tmp/h/*.app $tmp/; hdiutil detach -quiet $tmp/h
  one=($tmp/Helium*.app); print -r -- $one/Contents/MacOS/$(plutil -extract CFBundleExecutable raw $one/Contents/Info.plist) > $tmp/browser
fi
cat $tmp/browser; $tmp/lag "$(<$tmp/browser)" $bin/extension $tmp
