#!/bin/zsh
# The self-test in an app that is already built and signed:  zsh tests/signed.sh "<path of the app>"
# Safe on anyone's Mac: a library of its own in a temporary folder, no mouse. A window shows up for some seconds.
emulate -L zsh
app=${1:?which app}; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cp -R "${0:A:h}/stream" "$tmp/Stream"
print 'Testing it, half a minute, the first time up to two…'
"$app/Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$app/Contents/Info.plist")" --selftest "$tmp" -"Original Look" NO -"Original Look of Posts" NO > /dev/null 2> "$tmp/log" & job=$!
for _ in {1..360}; do [[ -f $tmp/result.txt ]] && break; kill -0 $job 2> /dev/null || break; sleep 0.5; done
kill $job 2> /dev/null; wait 2> /dev/null
[[ -f $tmp/result.txt ]] || { print 'The self-test stopped in the middle. Its last steps:'; grep -E '^(ok|FAIL)' "$tmp/log" | tail -4; exit 1 }
grep -E '^(FAIL|skip)' "$tmp/result.txt"; tail -1 "$tmp/result.txt"; print
tail -1 "$tmp/result.txt" | grep -q '^ALL PASS'
