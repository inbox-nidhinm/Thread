#!/bin/bash
# Builds Thread and puts a double-clickable copy at build/Thread.app.
#
#     ./make-app.sh            Release build
#     ./make-app.sh debug      Debug build
set -euo pipefail
cd "$(dirname "$0")"

# Twine's sound code and drawing engine come from the pinned submodule.
if [[ ! -e Vendor/Twine/Packages/MotionSound/Package.swift || ! -e Vendor/Twine/Packages/MotionEngine/Package.swift ]]; then
    git submodule update --init Vendor/Twine
fi

case "${1:-release}" in
    debug|Debug) CONFIG=Debug ;;
    *) CONFIG=Release ;;
esac

# The version is the number of builds listed in Thread/VersionHistory.swift, so
# the bundle, Settings and the card always agree. The bundle's inner version is
# the push count, which only goes up: macOS opens a project with the copy that
# has the highest one, so an older copy never wins. The project file says both.
VERSION=$(grep -c '^        \.init(date:' Thread/VersionHistory.swift)
PUSHES=$(sed -n -E 's/^    static let pushes = ([0-9]+)$/\1/p' Thread/VersionHistory.swift)
if ! grep -q "MARKETING_VERSION = $VERSION;" Thread.xcodeproj/project.pbxproj \
        || ! grep -q "CURRENT_PROJECT_VERSION = $PUSHES;" Thread.xcodeproj/project.pbxproj; then
    sed -i '' -E "s/MARKETING_VERSION = [0-9.]+;/MARKETING_VERSION = $VERSION;/; s/CURRENT_PROJECT_VERSION = [0-9.]+;/CURRENT_PROJECT_VERSION = $PUSHES;/" Thread.xcodeproj/project.pbxproj
fi

LOG=build/xcodebuild.log
mkdir -p build
if ! xcodebuild -project Thread.xcodeproj -scheme Thread -configuration "$CONFIG" \
        -derivedDataPath build/DerivedData build > "$LOG" 2>&1; then
    grep -E "error:" "$LOG" | sort -u || true
    echo "build failed, full log in $LOG"
    exit 1
fi

# Warnings are treated as failures of the milestone, so they are always shown.
grep -E "warning:" "$LOG" | grep -v "appintentsmetadataprocessor" | sort -u || true

rm -rf build/Thread.app
cp -R "build/DerivedData/Build/Products/$CONFIG/Thread.app" build/Thread.app
echo "built build/Thread.app (build $VERSION, $CONFIG)"
