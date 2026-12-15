#!/bin/zsh
# Reproduce the self-update handoff in a separate, windowless signed app.
# Never register a login service or launch/terminate the user's Ripple.
set -euo pipefail
cd "${0:A:h:h}"
source Scripts/identity.sh
source Scripts/signing.sh
ripple_choose_signer
if [[ "$signing_identity" == "-" ]]; then
    echo "This test needs a local signing identity." >&2
    exit 1
fi

here="$(mktemp -d "${TMPDIR%/}/RippleFixture.XXXXXXXX")"
id="io.github.Niklex21.RippleFixture.${here:e}"
mkdir -p "$here/Scripts" "$here/Resources"
cp Scripts/{identity.sh,signing.sh,install.sh,Install.swift} "$here/Scripts/"
cp Resources/Info.plist "$here/Resources/"
echo "$id" > "$here/.ripple-bundle-id"
touch "$here/run.log"
xcrun swiftc Scripts/RestartFixture.swift -o "$here/Fixture"
for version in 1 2; do
    app="$here/Ripple.app"
    if [[ "$version" == 2 ]]; then app="$here/.build/package/Ripple.app"; fi
    contents="$app/Contents"
    mkdir -p "$contents/MacOS" "$contents/Library/LaunchAgents"
    cp "$here/Fixture" "$contents/MacOS/Ripple"
    cp Resources/Info.plist "$contents/Info.plist"
    plutil -replace CFBundleIdentifier -string "$id" "$contents/Info.plist"
    plutil -replace CFBundleVersion -string "$version" "$contents/Info.plist"
    plutil -replace CFBundleName -string RippleFixture "$contents/Info.plist"
    plutil -replace CFBundleDisplayName -string RippleFixture "$contents/Info.plist"
    job="$contents/Library/LaunchAgents/$id.session.plist"
    cp "Resources/$default_id.session.plist" "$job"
    plutil -replace Label -string "$id.session" "$job"
    codesign --force --sign "$signing_identity" --identifier "$id" --timestamp=none "$app"
done
open -gj "$here/Ripple.app"
for attempt in {1..80}; do
    if [[ -e "$here/start-2" ]] && grep -q '^Installed ' "$here/run.log"; then break; fi
    sleep 0.25
done
if [[ ! -e "$here/start-2" ]] || ! grep -q '^Installed ' "$here/run.log"; then
    echo "Self-update failed. See $here/run.log." >&2
    exit 1
fi
codesign --verify --deep --strict "$here/Ripple.app"
[[ "$(plutil -extract CFBundleVersion raw "$here/Ripple.app/Contents/Info.plist")" == 2 ]]
echo "Windowless test app updated and restarted itself."
# Let the new fixture finish its own bounded lifetime.
sleep 9
if [[ "$here" == "${TMPDIR%/}"/RippleFixture.???????? ]]; then /bin/rm -rf -- "$here"; fi
