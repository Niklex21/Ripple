#!/bin/zsh
# Verify that a changed build still satisfies the previous build's identity.
# All writes go to disposable copies. No apps are launched or installed.
set -euo pipefail
cd "${0:A:h:h}"
source Scripts/identity.sh
source Scripts/signing.sh
original="${1:-$PWD/.build/package/Ripple.app}"
ripple_bundle_matches "$original" || { echo "Build Ripple before testing its signature." >&2; exit 1; }
if ripple_is_adhoc "$original"; then
    echo "Ad-hoc test build. A stable signing identity is needed to test update continuity."
    exit 0
fi
ripple_choose_signer
fixture="$(mktemp -d "$PWD/.build/signing-test.XXXXXXXX")"
trap '[[ "$fixture" == "$PWD"/.build/signing-test.* ]] && /bin/rm -rf -- "$fixture"' EXIT
next="$fixture/Ripple.app"
ditto "$original" "$next"
# Change a signed resource so the two versions have different code hashes.
/usr/bin/plutil -insert RippleUpdateTest -bool true "$next/Contents/Info.plist"
/usr/bin/codesign --force --sign "$signing_identity" --identifier "$bundle_id" --timestamp=none "$next"
ripple_check_replacement "$original" "$next"
code_hash() {
    /usr/bin/codesign -d --verbose=4 "$1" 2>&1 | /usr/bin/sed -n 's/^CDHash=//p'
}
before="$(code_hash "$original")"
after="$(code_hash "$next")"
if [[ -z "$before" || -z "$after" || "$before" == "$after" ]]; then
    echo "Expected distinct code hashes for the two test builds." >&2
    exit 1
fi
# The bundle metadata still matches, but the signing identifier differs.
/usr/bin/codesign --force --sign "$signing_identity" --identifier "$bundle_id.test" --timestamp=none "$next"
/usr/bin/codesign --verify --deep --strict "$next"
if ripple_check_replacement "$original" "$next" >/dev/null 2>&1; then
    echo "The installer accepted an unrelated signing identifier." >&2
    exit 1
fi
echo "Rejected a different signing identifier."
/usr/bin/codesign --force --sign - --identifier "$bundle_id" --timestamp=none "$next"
if ripple_check_replacement "$original" "$next" >/dev/null 2>&1; then
    echo "An ad-hoc replacement passed a certificate requirement." >&2
    exit 1
fi
echo "Rejected an ad-hoc replacement."
