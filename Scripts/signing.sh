# Sourced by the build and install scripts. Do not write certificate names
# (which can include an email address) or requirements to the build log.
ripple_requirement() {
    /usr/bin/codesign -d -r- "$1" 2>&1 | /usr/bin/sed -n 's/^designated => //p'
}

ripple_is_adhoc() {
    /usr/bin/codesign -d --verbose=4 "$1" 2>&1 | /usr/bin/grep -Fx 'Signature=adhoc' >/dev/null
}

ripple_bundle_matches() {
    [[ -d "$1/Contents" && ! -L "$1" && ! -L "$1/Contents" &&
        "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$1/Contents/Info.plist")" == "$bundle_id" &&
        "$(/usr/bin/plutil -extract CFBundleExecutable raw "$1/Contents/Info.plist")" == "Ripple" ]]
}

ripple_choose_signer() {
    # Resolve an explicit override or a checkout-local public fingerprint.
    # Missing private keys are a signing error, never a reason to fall back.
    signing_identity="${RIPPLE_SIGNING_IDENTITY:-}"
    if [[ -z "$signing_identity" && -f .ripple-signing-identity ]]; then
        signing_identity="$(<.ripple-signing-identity)"
        if [[ ! "$signing_identity" =~ '^[0-9A-Fa-f]{40}$' ]]; then
            echo "Invalid Ripple signing fingerprint. Expected 40 hexadecimal characters." >&2
            return 1
        fi
    fi
    if ripple_bundle_matches "$installed_app"; then
        /usr/bin/codesign --verify --deep --strict "$installed_app" || return 1
        if ! ripple_is_adhoc "$installed_app"; then
            if [[ -z "$signing_identity" ]]; then
                signing_identity=$(/usr/bin/codesign -dv --verbose=4 "$installed_app" 2>&1 |
                    /usr/bin/awk '/^Authority=/ && !n++ {sub(/^Authority=/,"");print}') || return 1
            fi
            if [[ -z "$signing_identity" || "$signing_identity" == "-" || "$signing_identity" == "(unavailable)" ]]; then
                echo "Cannot recover the installed signing identity. Refusing to fall back to ad-hoc signing." >&2
                return 1
            fi
        fi
    fi
    if [[ -z "$signing_identity" ]]; then
        signing_identity="-"
        echo "Using an ad-hoc build. For persistent permissions choose a local signing identity before installing." >&2
    fi
}

ripple_check_replacement() {
    local old="$1" candidate="$2" old_rule new_rule
    ripple_bundle_matches "$candidate" || { echo "Unexpected replacement application." >&2; return 1; }
    /usr/bin/codesign --verify --deep --strict "$candidate" || return 1
    if [[ ! -e "$old" ]]; then return 0; fi
    ripple_bundle_matches "$old" || { echo "Another application uses the destination. No files changed." >&2; return 1; }
    /usr/bin/codesign --verify --deep --strict "$old" || return 1
    if ripple_is_adhoc "$old"; then
        echo "Replacing an ad-hoc build. macOS may need a one-time approval."
        return 0
    fi
    if ripple_is_adhoc "$candidate"; then
        echo "Refusing to replace a signed installation with an ad-hoc build." >&2
        return 1
    fi

    # Verify both directions, including the exact identifier and certificate
    # requirements supplied by macOS. Never synthesize a weaker requirement.
    old_rule="$(ripple_requirement "$old")" || return 1
    new_rule="$(ripple_requirement "$candidate")" || return 1
    if [[ -z "$old_rule" || -z "$new_rule" ]] ||
        ! /usr/bin/codesign --verify --strict -R="$old_rule" "$candidate" ||
        ! /usr/bin/codesign --verify --strict -R="$new_rule" "$old"; then
        echo "Signing requirements differ. The installed copy has not been changed." >&2
        return 1
    fi
    echo "Verified signing continuity in both directions."
}
