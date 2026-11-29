#!/bin/sh
# Xcode Cloud: runs after each xcodebuild action.
# After a successful archive, writes TestFlight "What to Test" notes from recent commits.
set -eu

cd "${CI_PRIMARY_REPOSITORY_PATH:-$(dirname "$0")/..}"

if [ "${CI_XCODEBUILD_ACTION:-}" = "archive" ] && [ "${CI_XCODEBUILD_EXIT_CODE:-1}" = "0" ]; then
  mkdir -p TestFlight
  {
    echo "Build ${CI_BUILD_NUMBER:-?} from ${CI_BRANCH:-unknown branch}"
    echo ""
    git log -10 --pretty=format:'- %s' 2>/dev/null || echo "- (no git history available)"
  } > TestFlight/WhatToTest.en-US.txt
  echo "Wrote TestFlight/WhatToTest.en-US.txt"
fi
