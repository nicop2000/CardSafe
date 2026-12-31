#!/bin/bash
# Runs the unit tests on this Mac, without a certificate and with a keychain in memory (memory-keychain.m).
# The app gets an identifier of its own, so it shares nothing with an installed CardSafe.
set -euo pipefail
BUILD=${BUILD_DIR:-$PWD/build/mac-tests}
RESULT=${RESULT_BUNDLE:-$PWD/build/MacUnitTests.xcresult}

xcodebuild -version
mkdir -p "$BUILD"
xcrun clang -dynamiclib -fobjc-arc -framework Foundation -framework Security \
  -o "$BUILD/memory-keychain.dylib" .github/scripts/memory-keychain.m

xcodebuild build-for-testing \
  -project CardSafe.xcodeproj \
  -scheme CardSafe \
  -testPlan UnitTests \
  -destination "platform=macOS,arch=arm64" \
  -derivedDataPath "$BUILD/DerivedData" \
  APP_BUNDLE_IDENTIFIER=de.petersen.nico.cardsafe.unittests \
  CODE_SIGNING_ALLOWED=NO

RUN=$(ls "$BUILD"/DerivedData/Build/Products/*.xctestrun)
# Without the keychain in memory nearly every test would fail, and with a signed app it would reach the real one.
python3 - "$RUN" "$BUILD/memory-keychain.dylib" <<'P'
import plistlib, sys
path, library = sys.argv[1:]
with open(path, "rb") as file:
    run = plistlib.load(file)
targets = [target for configuration in run["TestConfigurations"] for target in configuration["TestTargets"]]
assert targets, "no test target in " + path
for target in targets:
    environment = target.setdefault("TestingEnvironmentVariables", {})
    loaded = environment.get("DYLD_INSERT_LIBRARIES")
    environment["DYLD_INSERT_LIBRARIES"] = ":".join(filter(None, [loaded, library]))
with open(path, "wb") as file:
    plistlib.dump(run, file)
P

xcodebuild test-without-building \
  -xctestrun "$RUN" \
  -destination "platform=macOS,arch=arm64" \
  -resultBundlePath "$RESULT"
