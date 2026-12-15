#!/bin/zsh
# Offline regression suite. No CGEvent posting, active windows or desktop capture.
set -euo pipefail
cd "${0:A:h:h}"
swift test -c release -j 3
./Scripts/build.sh "$@"
app="$PWD/dist/Ripple.app"
if [[ "${1:-}" == "--staged" ]]; then app="$PWD/.build/package/Ripple.app"; fi
program="$app/Contents/MacOS/Ripple"
"$program" --verify-ui
"$program" --render .build/previews/release --all
"$program" --render .build/previews/release-dark --small --dark --all
codesign --verify --deep --strict --verbose=2 "$app"
./Scripts/verify-signing.sh "$app"
echo "Light and dark appearance checks are in .build/previews."
