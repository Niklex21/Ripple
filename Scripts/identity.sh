# Resolve the build identity without executing local configuration.
# Both the launch service and the app use this identifier.
default_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw Resources/Info.plist)"
install_dir="${RIPPLE_INSTALL_DIR:-$HOME/Applications}"
installed_app="$install_dir/Ripple.app"
bundle_id="$default_id"
if [[ -f .ripple-bundle-id ]]; then
    bundle_id="$(<.ripple-bundle-id)"
    if [[ ! "$bundle_id" =~ '^[a-zA-Z0-9-]+(\.[a-zA-Z0-9-]+)+$' ]]; then
        echo "The local Ripple bundle identifier is invalid." >&2
        exit 1
    fi
fi
