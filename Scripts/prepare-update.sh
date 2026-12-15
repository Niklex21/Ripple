#!/bin/zsh
# Produce a source-only update from a clean commit on the release Mac.
set -euo pipefail
cd "${0:A:h:h}"
if [[ -n "$(git status --porcelain)" ]]; then
    echo "Commit or set aside local changes before preparing a release." >&2
    exit 1
fi
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
build=$(plutil -extract CFBundleVersion raw Resources/Info.plist)
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && "$build" == <1-> ]]
out="$PWD/.build/release-$version-$build"
mkdir -p "$out"
# Never include a locally signed binary, user preferences or signing files.
git archive --format=zip --prefix=Ripple/ -o "$out/Ripple-source.zip" HEAD \
    Package.swift Resources Sources Tests Scripts .swift-format
xcrun swift Scripts/Release.swift "$out/Ripple-source.zip" > "$out/ripple-update.json"
[[ "$(plutil -extract build raw "$out/ripple-update.json")" == "$build" ]]
[[ "$(plutil -extract version raw "$out/ripple-update.json")" == "$version" ]]
echo "Prepared v$version ($build) at $(git rev-parse HEAD)"
echo "$out"
