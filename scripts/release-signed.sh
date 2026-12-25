#!/bin/sh
# Builds a signed, notarised Lanyard DMG that opens on any Mac without a warning. If the
# GitHub release for that version exists, it uploads the DMG there. It never creates one.
#
#   VERSION=0.1.0 scripts/release-signed.sh
#
# Needs, once per Mac:
#   - a "Developer ID Application" certificate in the login keychain
#   - notarisation credentials saved under the profile name "edgenotes", shared with EdgeNotes:
#     xcrun notarytool store-credentials edgenotes --apple-id <you@example.com> --team-id <TEAMID>
#     Set NOTARY_PROFILE to use another name.
set -e
cd "$(dirname "$0")/.."

VERSION="${VERSION:?Set VERSION, e.g. VERSION=0.1.0}"
PROFILE="${NOTARY_PROFILE:-edgenotes}"
DMG="Lanyard-$VERSION.dmg"

IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)
[ -n "$IDENTITY" ] || { echo "No Developer ID Application certificate in the keychain." >&2; exit 1; }
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
    || { echo "No notarisation credentials saved as \"$PROFILE\". See the top of this script." >&2; exit 1; }

VERSION="$VERSION" UNIVERSAL=1 ./build.sh

# Notarisation needs the hardened runtime, which needs the entitlements for calendar and music.
codesign --force --options runtime --entitlements Config/Lanyard.entitlements --timestamp --sign "$IDENTITY" Lanyard.app
codesign --verify --strict --verbose=2 Lanyard.app

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

notarise() {
    echo "Sending $1 to Apple for notarisation (usually a few minutes)..."
    xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait | tee "$STAGE/result"
    grep -q "status: Accepted" "$STAGE/result"
}

# The app gets its own ticket, so it opens offline once it's out of the DMG.
ditto -c -k --keepParent Lanyard.app "$STAGE/Lanyard.zip"
notarise "$STAGE/Lanyard.zip"
xcrun stapler staple Lanyard.app

mkdir "$STAGE/dmg"
ditto Lanyard.app "$STAGE/dmg/Lanyard.app"
ln -s /Applications "$STAGE/dmg/Applications"
hdiutil create -volname Lanyard -srcfolder "$STAGE/dmg" -format UDZO -ov "$DMG" >/dev/null
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
notarise "$DMG"
xcrun stapler staple "$DMG"

# Gatekeeper's own verdict, as another Mac would see it.
spctl --assess --type open --context context:primary-signature -v "$DMG"

if gh release view "v$VERSION" >/dev/null 2>&1; then
    # The website links to releases/latest/download/Lanyard.dmg, so every release needs this copy.
    cp "$DMG" "$STAGE/Lanyard.dmg"
    gh release upload "v$VERSION" "$DMG" "$STAGE/Lanyard.dmg" --clobber
    echo "Uploaded $DMG and Lanyard.dmg to release v$VERSION"
else
    echo "$DMG is ready. There's no release v$VERSION on GitHub yet. Create it as a draft, then run this again"
    echo "so the release gets both $DMG and the Lanyard.dmg the website links to."
fi
