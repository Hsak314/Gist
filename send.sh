#!/bin/bash
# Sends finished work to be tested on GitHub's Mac; what passes becomes main. Needs only Git.
#   bash send.sh        pushes the current branch
#   bash send.sh wait   waits up to 9 minutes for the result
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
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first."; exit 1; }
git fetch -q origin main || { echo "GitHub couldn't be reached."; exit 1; }
branch=$(git branch --show-current)
if [ -z "$branch" ] || [ "$branch" = main ]; then branch=work-$(date +%m%d%H%M%S); git checkout -q -b "$branch"; fi
git merge -q --no-edit FETCH_HEAD || { echo "main changed in the same places. Sort out the conflict, commit, and run this again."; exit 1; }
git push -q -u origin "$branch" || { echo "GitHub refused the branch $branch."; exit 1; }
echo "Sent. Next: bash send.sh wait"
