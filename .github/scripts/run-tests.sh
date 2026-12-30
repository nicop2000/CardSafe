#!/bin/bash
# Runs one test plan of the scheme on an iPhone simulator. Usage: run-tests.sh <test plan>
set -euo pipefail
PLAN=$1

xcodebuild -version
# The first iPhone simulator the scheme can run on with this Xcode.
# A fresh runner sometimes lists no simulators on the first call, so it is asked up to three times.
for ATTEMPT in 1 2 3; do
  DESTINATIONS=$(xcodebuild -project CardSafe.xcodeproj -scheme CardSafe -showdestinations 2>&1 || true)
  SIMULATOR=$(awk '/platform:iOS Simulator/ && /name:iPhone/ && !/error:/ && !found { if (match($0, /id:[0-9A-F-]+/)) { print substr($0, RSTART + 3, RLENGTH - 3); found = 1 } }' <<< "$DESTINATIONS")
  if [ -n "$SIMULATOR" ]; then break; fi
  echo "Attempt $ATTEMPT found no iPhone simulator for the scheme:"
  echo "$DESTINATIONS"
  sleep 20
done
if [ -z "$SIMULATOR" ]; then
  echo "No iPhone simulator fits the scheme. Installed runtimes:"
  xcrun simctl list runtimes
  exit 1
fi

xcodebuild test \
  -project CardSafe.xcodeproj \
  -scheme CardSafe \
  -testPlan "$PLAN" \
  -destination "platform=iOS Simulator,id=$SIMULATOR" \
  -resultBundlePath "build/$PLAN.xcresult"
