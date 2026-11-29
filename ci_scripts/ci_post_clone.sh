#!/bin/sh
# Xcode Cloud: runs right after the repo is cloned, before dependencies resolve.
# The generated RuckusRoom.xcodeproj is committed, so normally there's nothing to do.
# If someone forgot to commit it, regenerate it from project.yml so the build still works.
set -eu

cd "${CI_PRIMARY_REPOSITORY_PATH:-$(dirname "$0")/..}"

if [ ! -d "RuckusRoom.xcodeproj" ]; then
  echo "RuckusRoom.xcodeproj missing; generating it with XcodeGen."
  brew install xcodegen
  xcodegen generate
fi
