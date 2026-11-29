#!/usr/bin/env bash
# Builds the Debug app with signing turned off into this checkout's own `.build/xcode`, and
# prints the .app's path last. The bundle id takes this checkout's folder name as a suffix,
# `com.thedevdavid.skyve-macos.debug.<folder>`, so apps built in parallel worktrees run side
# by side. `--release` builds the Release configuration instead, which keeps the plain bundle
# id. Extra arguments go to xcodebuild.
#
#   tools/build-app.sh [--release] [<xcodebuild arguments>]
set -euo pipefail

repo="$(cd "$(dirname "$0")/.." && pwd)"
configuration=Debug
if [[ "${1:-}" == "--release" ]]; then
    configuration=Release
    shift
fi
derived="$repo/.build/xcode"
# A bundle id component allows only letters, digits, `-` and `.`.
suffix=".debug.$(basename "$repo" | tr -c 'A-Za-z0-9-\n' '-')"

xcodebuild build \
    -project "$repo/skyve-macos.xcodeproj" \
    -scheme skyve-macos \
    -configuration "$configuration" \
    -destination 'platform=macOS,arch=arm64' \
    -derivedDataPath "$derived" \
    CODE_SIGNING_ALLOWED=NO \
    SKYVE_BUNDLE_SUFFIX="$suffix" \
    -quiet \
    "$@" >&2

echo "$derived/Build/Products/$configuration/skyve-macos.app"
