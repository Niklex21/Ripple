#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
source Scripts/identity.sh
source Scripts/signing.sh
ripple_choose_signer
export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
swift build -c release -j 3
bin="$(swift build -c release --show-bin-path)"
build="$PWD/.build/package"
app="$build/Ripple.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Library/LaunchAgents" dist
cp "$bin/Ripple" "$app/Contents/MacOS/Ripple"
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ "$signing_identity" != "-" ]]; then
    /usr/bin/plutil -insert RippleCanUpdate -bool true "$app/Contents/Info.plist"
fi
agent="${bundle_id}.session.plist"
cp "Resources/${default_id}.session.plist" "$app/Contents/Library/LaunchAgents/$agent"
if [[ "$bundle_id" != "$default_id" ]]; then
    /usr/bin/plutil -replace CFBundleIdentifier -string "$bundle_id" "$app/Contents/Info.plist"
    /usr/bin/plutil -replace Label -string "${bundle_id}.session" "$app/Contents/Library/LaunchAgents/$agent"
fi
plutil -lint "$app/Contents/Info.plist" "$app/Contents/Library/LaunchAgents/$agent"
xcrun swift Scripts/Icon.swift "$build/AppIcon.iconset"
iconutil -c icns "$build/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign "$signing_identity" --identifier "$bundle_id" --timestamp=none "$app"
codesign --verify --deep --strict "$app"
if ripple_bundle_matches "$installed_app"; then
    ripple_check_replacement "$installed_app" "$app"
fi
# Never overwrite a running Mach-O in place. The staging flag also supports
# checking an update while an older copy of Ripple is still in use.
if [[ "${1:-}" == "--staged" ]]; then
    echo "Staged in $app"
    exit 0
fi
for pid in $(/usr/bin/pgrep -x Ripple || true); do
    if [[ "$(/bin/ps -p "$pid" -o comm=)" == "$PWD/dist/Ripple.app/Contents/MacOS/Ripple" ]]; then
        echo "Ripple is using the current dist bundle. The verified new build is in $app." >&2
        exit 1
    fi
done
ditto "$app" "dist/Ripple.app"
codesign --verify --deep --strict "dist/Ripple.app"
echo "Ready in $PWD/dist/Ripple.app"
