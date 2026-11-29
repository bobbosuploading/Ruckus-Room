#!/bin/sh
# Xcode Cloud: runs before each xcodebuild action (build, test, analyze, archive).
set -eu

cd "${CI_PRIMARY_REPOSITORY_PATH:-$(dirname "$0")/..}"

echo "Workflow: ${CI_WORKFLOW:-local}  Action: ${CI_XCODEBUILD_ACTION:-n/a}  Branch: ${CI_BRANCH:-n/a}  Build: ${CI_BUILD_NUMBER:-n/a}"

# Fail early on broken content files rather than at runtime on the TV.
status=0
for file in $(find Content -name '*.json'); do
  if ! /usr/bin/python3 -m json.tool "$file" > /dev/null 2>&1; then
    if ! plutil -lint -s "$file" > /dev/null 2>&1; then
      echo "error: invalid JSON in $file"
      status=1
    fi
  fi
done
exit $status
