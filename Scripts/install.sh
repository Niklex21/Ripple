#!/bin/zsh
# Build and verify everything before touching a running copy or its login item.
set -euo pipefail
cd "${0:A:h:h}"
source Scripts/identity.sh
source Scripts/signing.sh
mode="install"
if [[ $# -eq 1 && "$1" == "--restart" ]]; then
    mode="restart"
elif [[ $# -ne 0 ]]; then
    echo "Usage: ./Scripts/install.sh [--restart]" >&2
    exit 64
fi
if [[ "$install_dir" != /* ]]; then
    echo "Choose an absolute RIPPLE_INSTALL_DIR." >&2
    exit 1
fi
if [[ -e "$installed_app" || -L "$installed_app" ]]; then
    ripple_bundle_matches "$installed_app" || {
        echo "The destination has a different app or bundle ID. Nothing changed." >&2
        exit 1
    }
fi

./Scripts/build.sh --staged
mkdir -p "$install_dir"
staging="$(mktemp -d "$install_dir/.Ripple-install.XXXXXXXX")"
candidate="$staging/Ripple.app"
ripple_clean_staging() {
    if [[ "$staging" == "$install_dir"/.Ripple-install.* && ! -e "$staging/.exchanging" ]]; then
        /bin/rm -rf -- "$staging"
    else
        echo "Previous copy retained in $staging" >&2
    fi
}
trap ripple_clean_staging EXIT
ditto .build/package/Ripple.app "$candidate"
ripple_check_replacement "$installed_app" "$candidate"

# Keep the old contents on the same volume until the new copy verifies.
# If installation fails the temporary directory remains available for recovery.
prior_signing=regular
if [[ -e "$installed_app" ]] && ripple_is_adhoc "$installed_app"; then
    prior_signing=adhoc
fi
xcrun swift Scripts/Install.swift "$installed_app" "$candidate" "$bundle_id" "$mode" "$prior_signing"
codesign --verify --deep --strict "$installed_app"
if [[ -e "$staging/.exchanging" ]]; then /bin/rm -- "$staging/.exchanging"; fi
echo "Installed $installed_app"
