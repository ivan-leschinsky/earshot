#!/usr/bin/env bash
# Builds Earshot.dmg for people, Earshot.zip and appcast.xml for updates, for the release tag vX.Y.Z, into build/release
# (ADR-0019).
#
#   EARSHOT_RELEASE_KEYCHAIN  keychain with the "Earshot Release Signing" certificate
#   SPARKLE_ED_PRIVATE_KEY    EdDSA private key; installed copies accept only updates signed with it
#
# It never installs or launches the app.
set -euo pipefail

TAG="${1:-}"
[[ "$TAG" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Usage: $0 vX.Y.Z" >&2; exit 1; }
: "${EARSHOT_RELEASE_KEYCHAIN:?}" "${SPARKLE_ED_PRIVATE_KEY:?}"

IDENTITY_NAME="Earshot Release Signing"
REPO_URL="https://github.com/ivan-leschinsky/earshot"
FEED_URL="https://earshot.vano.dev/appcast.xml"
VERSION="${TAG#v}"

cd "$(dirname "$0")/.."
[ "$(git rev-parse --is-shallow-repository)" = false ] || { echo "The build number needs the full history." >&2; exit 1; }
BUILD="$(git rev-list --count HEAD)"
PUBLIC_KEY="$(cat scripts/sparkle-public-key.txt)"
IDENTITY="$(security find-identity -p codesigning "$EARSHOT_RELEASE_KEYCHAIN" |
  awk -v name="\"$IDENTITY_NAME\"" 'index($0, name) { print $2; exit }')"
[ -n "$IDENTITY" ] || { echo "No \"$IDENTITY_NAME\" in $EARSHOT_RELEASE_KEYCHAIN." >&2; exit 1; }

make app SIGN_IDENTITY=- DEVELOPMENT_TEAM= XCODEBUILD_SETTINGS="MARKETING_VERSION=$VERSION CURRENT_PROJECT_VERSION=$BUILD"

OUT=build/release
APP="$OUT/Earshot.app"
rm -rf "$OUT" && mkdir -p "$OUT"
ditto build/Build/Products/Release/Earshot.app "$APP"
plutil -replace SUFeedURL -string "$FEED_URL" "$APP/Contents/Info.plist"
plutil -replace SUPublicEDKey -string "$PUBLIC_KEY" "$APP/Contents/Info.plist"

# The licences of what the app includes ask for this.
for package in llama.cpp:vendor/llama.cpp-LICENSE FluidAudio:build/SourcePackages/checkouts/FluidAudio/LICENSE \
  Sparkle:build/SourcePackages/artifacts/sparkle/Sparkle/LICENSE; do
  printf '==== %s ====\n\n' "${package%%:*}"
  cat "${package#*:}"
  printf '\n\n'
done > "$APP/Contents/Resources/ThirdPartyNotices.txt"

# One certificate for every release: macOS ties the microphone and system audio permissions to it, so they survive
# updates. Inside out, because each seal covers what it contains.
sign() { codesign --force --options runtime --timestamp=none --sign "$IDENTITY" --keychain "$EARSHOT_RELEASE_KEYCHAIN" "$@"; }
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$SPARKLE/XPCServices" "$SPARKLE/Versions/Current/XPCServices"  # only for sandboxed apps
sign "$SPARKLE/Versions/Current/Autoupdate" "$SPARKLE/Versions/Current/Updater.app"
sign "$SPARKLE"
sign "$APP/Contents/Helpers/llama-server"
sign --entitlements Earshot/Earshot.entitlements "$APP"
codesign --verify --deep --strict "$APP"
[ "$(lipo -archs "$APP/Contents/MacOS/Earshot")" = arm64 ]

ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/Earshot.zip"

# The first install: a window with the app next to Applications. DS_Store holds the positions of the two icons.
mkdir "$OUT/dmg"
ditto "$APP" "$OUT/dmg/Earshot.app"
ln -s /Applications "$OUT/dmg/Applications"
cp scripts/dmg-DS_Store "$OUT/dmg/.DS_Store"
hdiutil create -quiet -volname Earshot -srcfolder "$OUT/dmg" -fs HFS+ -format ULFO "$OUT/Earshot.dmg"
rm -rf "$OUT/dmg"
(cd "$OUT" && shasum -a 256 Earshot.dmg Earshot.zip > SHA256SUMS)

# The tag's message is the release notes. ("]]>" would end the CDATA early.)
git tag -l --format='%(contents:body)' "$TAG" | sed 's/]]>//g' > "$OUT/notes.md"
SIGNATURE="$(printf '%s' "$SPARKLE_ED_PRIVATE_KEY" |
  build/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update --ed-key-file - "$OUT/Earshot.zip")"
# sign_update reports some errors on standard output and still exits 0.
[[ "$SIGNATURE" =~ ^sparkle:edSignature=\"[A-Za-z0-9+/=]+\"\ length=\"[0-9]+\"$ ]] || { echo "sign_update: $SIGNATURE" >&2; exit 1; }
cat > "$OUT/appcast.xml" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Earshot</title>
    <item>
      <title>Earshot $VERSION</title>
      <pubDate>$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description sparkle:format="markdown"><![CDATA[$(cat "$OUT/notes.md")]]></description>
      <enclosure url="$REPO_URL/releases/download/$TAG/Earshot.zip" type="application/octet-stream" $SIGNATURE />
    </item>
  </channel>
</rss>
XML
xmllint --noout "$OUT/appcast.xml"
echo "Packaged Earshot $VERSION ($BUILD) in $OUT"
