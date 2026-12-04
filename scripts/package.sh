#!/bin/bash
# Packages build/bterm.app for release:
#   dist/bterm.zip   the app, zipped with ditto (what the Homebrew cask installs)
#   dist/bterm.dmg   a disk image with the app, an Applications shortcut and a designed
#                    window (laid out by dmgbuild, see scripts/dmg-settings.py)
#   dist/SHA256SUMS
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/bterm.app"
[ -d "$APP" ] || { echo "no $APP, run ./build.sh first" >&2; exit 1; }
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"

rm -rf dist && mkdir -p dist
ditto -c -k --sequesterRsrc --keepParent "$APP" dist/bterm.zip

# dmgbuild writes the Finder window layout without scripting Finder, so it works on CI.
DMGBUILD_VERSION="1.6.5"
VENV="build/dmgbuild-venv"
if ! "$VENV/bin/dmgbuild" --help >/dev/null 2>&1 || ! "$VENV/bin/pip" show dmgbuild 2>/dev/null | grep -qx "Version: $DMGBUILD_VERSION"; then
    echo "› installing dmgbuild $DMGBUILD_VERSION"
    rm -rf "$VENV"
    python3 -m venv "$VENV"
    "$VENV/bin/pip" install --quiet --disable-pip-version-check "dmgbuild==$DMGBUILD_VERSION"
fi

# hdiutil sometimes reports "Resource busy" on CI machines; a retry clears it.
for attempt in 1 2 3 4 5; do
    rm -f dist/bterm.dmg
    if "$VENV/bin/dmgbuild" -s scripts/dmg-settings.py \
        -D app="$APP" -D icon=build/AppIcon.icns -D background=Resources/dmg/background.png \
        "bterm $VERSION" dist/bterm.dmg; then
        break
    fi
    [ "$attempt" = 5 ] && { echo "dmgbuild failed" >&2; exit 1; }
    sleep $((attempt * 3))
done

if [ -n "${CODESIGN_IDENTITY:-}" ]; then
    codesign --force --sign "$CODESIGN_IDENTITY" --timestamp dist/bterm.dmg
fi

(cd dist && shasum -a 256 bterm.zip bterm.dmg > SHA256SUMS)
echo "› packaged bterm $VERSION"
sed 's/^/  /' dist/SHA256SUMS
