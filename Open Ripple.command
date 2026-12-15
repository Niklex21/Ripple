#!/bin/zsh
set -eu
cd "${0:A:h}"
source Scripts/identity.sh
installed="$HOME/Applications/Ripple.app"
if [[ -x "$installed/Contents/MacOS/Ripple" ]] && [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$installed/Contents/Info.plist")" == "$bundle_id" ]]; then
    open "$installed"
    exit
fi
if [[ ! -x dist/Ripple.app/Contents/MacOS/Ripple ]]; then
    ./Scripts/build.sh
fi
open "$PWD/dist/Ripple.app"
