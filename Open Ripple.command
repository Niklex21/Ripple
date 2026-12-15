#!/bin/zsh
set -eu
cd "${0:A:h}"
source Scripts/identity.sh
source Scripts/signing.sh
if [[ ! -e "$installed_app" ]]; then
    ./Scripts/install.sh
fi
ripple_bundle_matches "$installed_app" || {
    echo "A different app is installed at $installed_app. Check the local bundle identifier." >&2
    exit 1
}
if [[ ! -x "$installed_app/Contents/MacOS/Ripple" ]]; then
    echo "The installed Ripple executable is missing." >&2
    exit 1
fi
open "$installed_app"
