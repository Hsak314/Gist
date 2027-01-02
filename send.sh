#!/bin/bash
# Sends finished work to GitHub. Needs only Git.
#   bash send.sh        pushes the current branch. What isn't about macOS is tested there (workflow Sites), if the extension or the pages' code changed
#   bash send.sh here   on the owner's Mac, after the signed self-test passed there: checks that the pushed branch compiles, then makes it main
#   bash send.sh wait   only after starting the workflow Test by hand, on GitHub's Macs: waits up to 9 minutes for the result
set -u
cd "$(dirname "$0")" || exit 1
if [ "${1:-}" = wait ]; then
  sha=$(git rev-parse HEAD)
  for _ in $(seq 54); do
    if git fetch -q origin "refs/results/$sha" 2> /dev/null; then
      git log -1 --format=%B FETCH_HEAD
      case $(git log -1 --format=%s FETCH_HEAD) in PASSED*) exit 0 ;; *) exit 1 ;; esac
    fi
    sleep 10
  done
  echo "Still running. Run this again: bash send.sh wait"; exit 3
fi
if [ "${1:-}" = here ]; then
  [ "$(uname)" = Darwin ] || { echo "Only on a Mac."; exit 1; }
  git fetch -q origin || { echo "GitHub couldn't be reached."; exit 1; }
  [ "$(git rev-parse HEAD)" = "$(git rev-parse '@{u}')" ] || { echo "This isn't what is on GitHub. Nothing from a Mac goes to this public repository."; exit 1; }
  git merge-base --is-ancestor origin/main HEAD || { echo "main changed meanwhile. Merge it into this branch first."; exit 1; }
  echo "Checking that it compiles…"
  xcrun swiftc -typecheck -parse-as-library -swift-version 5 -module-name Gist -target arm64-apple-macos27.0 \
    -module-cache-path "$(mktemp -d)" $(find Sources -name '*.swift') > /tmp/gist-compile.$$ 2>&1 || { grep -A3 'error:' /tmp/gist-compile.$$ | head -80; rm -f /tmp/gist-compile.$$; echo "It doesn't compile. Nothing changed. Paste this to Claude."; exit 1; }
  rm -f /tmp/gist-compile.$$
  git push -q origin HEAD:refs/heads/main || { echo "GitHub refused it."; exit 1; }
  echo "It compiles, and main is this now."; exit 0
fi
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first."; exit 1; }
git fetch -q origin main || { echo "GitHub couldn't be reached."; exit 1; }
branch=$(git branch --show-current)
if [ -z "$branch" ] || [ "$branch" = main ]; then branch=work-$(date +%m%d%H%M%S); git checkout -q -b "$branch"; fi
git merge -q --no-edit FETCH_HEAD || { echo "main changed in the same places. Sort out the conflict, commit, and run this again."; exit 1; }
git push -q -u origin "$branch" || { echo "GitHub refused the branch $branch."; exit 1; }
echo "Sent. After the self-test on the Mac: bash send.sh here"
