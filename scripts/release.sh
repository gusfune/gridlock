#!/bin/bash
# AI-generated (Claude, Gridlock M7): builds, signs, notarizes, and zips a release.
#
# Usage: scripts/release.sh <version>
#
# <version> is x.y.z, or x.y.z-<stage>.<n> for a pre-release, such as 1.0.0-beta.1. The bundle
# version gets x.y.z, because macOS accepts numbers only there. About shows the stage as a label,
# such as "1.0.0 Beta 1". The zip, the tag, and the cask keep the full version.
#
# Environment:
#   SIGN_IDENTITY     Code signing identity. Default: the Developer ID Application identity of TEAM_ID.
#   TEAM_ID           Apple team ID of the identity. Required.
#   NOTARY_PROFILE    notarytool keychain profile. Or the three App Store Connect API key variables:
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#   Without notary credentials the script signs but does not notarize, and says so.
#   SENTRY_AUTH_TOKEN, SENTRY_ORG, SENTRY_PROJECT
#                     sentry-cli uploads the dSYMs for crash reports. Without all three, or without
#                     sentry-cli, the script keeps the dSYMs in .build/dsyms/<version> and says so.
#   RELEASE_NOTES     Optional Markdown file. The Sparkle update window shows it.
#
# The private EdDSA key that signs updates must be in the login keychain. Make it once with
# generate_keys from .build/release/derived/SourcePackages/artifacts/sparkle/Sparkle/bin, and back it
# up with generate_keys -x. Without that key, installed copies reject every update.
#
# Output in .build/release: Gridlock-<version>.zip, Gridlock-<version>.dmg, appcast.xml, and
# gridlock.rb, the cask with the version and the SHA-256 of the zip filled in. Upload the zip, the
# dmg, and appcast.xml to the GitHub release. Installed copies read appcast.xml from the latest release.
set -euo pipefail

version="${1:?usage: scripts/release.sh <version>}"
number="${version%%-*}"
label=""
if [[ ! "$number" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "error: version must start with x.y.z: $version" >&2
  exit 1
fi
if [[ "$version" == *-* ]]; then
  if [[ ! "${version#*-}" =~ ^([A-Za-z]+)\.?([0-9]*)$ ]]; then
    echo "error: pre-release must look like beta.1 or rc2: $version" >&2
    exit 1
  fi
  stage="${BASH_REMATCH[1]}"
  count="${BASH_REMATCH[2]}"
  # A short stage such as rc is an acronym: RC 2. A longer one gets a capital: Beta 1.
  if (( ${#stage} <= 2 )); then
    stage="$(printf '%s' "$stage" | tr '[:lower:]' '[:upper:]')"
  else
    stage="$(printf '%s' "${stage:0:1}" | tr '[:lower:]' '[:upper:]')${stage:1}"
  fi
  label="$stage${count:+ $count}"
fi
team="${TEAM_ID:?set TEAM_ID to the Apple team ID of the Developer ID identity}"
# The Developer ID identity of TEAM_ID, so a keychain with more than one team stays unambiguous.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning |
  sed -n -E "s/.*\"(Developer ID Application: .* \($team\))\"/\1/p" | head -n 1)}"
if [[ -z "$identity" ]]; then
  echo "error: no Developer ID Application identity for team $team in the keychain" >&2
  exit 1
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/.build/release"
derived="$out/derived"
app="$derived/Build/Products/Release/Gridlock.app"
zip="$out/Gridlock-$version.zip"

cd "$root"
rm -rf "$out"
mkdir -p "$out"
xcodegen generate --quiet
xcodebuild -project Gridlock.xcodeproj -scheme Gridlock -derivedDataPath "$derived" -quiet \
  -resolvePackageDependencies
sparkle_bin="$derived/SourcePackages/artifacts/sparkle/Sparkle/bin"
if ! public_key="$("$sparkle_bin/generate_keys" -p 2>/dev/null)"; then
  echo "error: no Sparkle EdDSA key in the keychain; run $sparkle_bin/generate_keys" >&2
  exit 1
fi
# Sparkle offers an update only when its build number is higher. Releases are cut from main, so the
# commit count only goes up.
build="$(git rev-list --count HEAD)"
# The command-line settings override Config/Signing.xcconfig and Config/Local.xcconfig.
xcodebuild -project Gridlock.xcodeproj -scheme Gridlock -configuration Release \
  -derivedDataPath "$derived" -quiet \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$team" \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO OTHER_CODE_SIGN_FLAGS="--timestamp" MARKETING_VERSION="$number" VERSION_LABEL="$label" \
  CURRENT_PROJECT_VERSION="$build" SPARKLE_PUBLIC_KEY="$public_key" OFFICIAL_BUILD=YES build

# Xcode signs the embedded Sparkle.framework but not the helpers inside it, which notarization checks.
# Inside out: each signature covers the code it contains.
sign() { codesign --force --sign "$identity" --options runtime --timestamp "$@"; }
sparkle="$app/Contents/Frameworks/Sparkle.framework"
sign "$sparkle/Versions/B/XPCServices/Installer.xpc"
sign --preserve-metadata=entitlements "$sparkle/Versions/B/XPCServices/Downloader.xpc"
sign "$sparkle/Versions/B/Autoupdate"
sign "$sparkle/Versions/B/Updater.app"
sign "$sparkle"
sign --preserve-metadata=entitlements,requirements,flags "$app"
codesign --verify --strict --deep "$app"
codesign --display --verbose=2 "$app" 2>&1 | grep -E "^(Authority|TeamIdentifier|Runtime)" || true

# Crash reports hold only addresses, so Sentry needs these dSYMs to show function names. They are
# kept outside $out, which the next run deletes.
dsyms="$root/.build/dsyms/$version"
rm -rf "$dsyms"
mkdir -p "$dsyms"
cp -R "$derived"/Build/Products/Release/*.dSYM "$dsyms/"
if [[ -n "${SENTRY_AUTH_TOKEN:-}" && -n "${SENTRY_ORG:-}" && -n "${SENTRY_PROJECT:-}" ]] &&
  command -v sentry-cli >/dev/null; then
  sentry-cli debug-files upload --org "$SENTRY_ORG" --project "$SENTRY_PROJECT" "$dsyms"
else
  echo "warning: dSYMs not uploaded to Sentry; they are in $dsyms" >&2
fi

# notarytool exits 0 for an Invalid submission too, so the status line decides.
notarize() {
  local result
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    result="$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --wait | tee /dev/stderr)"
  else
    result="$(xcrun notarytool submit "$1" --key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" \
      --issuer "${NOTARY_ISSUER_ID:?}" --wait | tee /dev/stderr)"
  fi
  if ! grep -q "status: Accepted" <<<"$result"; then
    echo "error: notarization of $1 failed; run xcrun notarytool log <id> for the reason" >&2
    exit 1
  fi
}
notarized=""
[[ -n "${NOTARY_PROFILE:-}${NOTARY_KEY_PATH:-}" ]] && notarized=1

ditto -c -k --keepParent "$app" "$zip"
if [[ -n "$notarized" ]]; then
  notarize "$zip"
  # The ticket is stapled to the app, so the zip is made again after the staple.
  xcrun stapler staple "$app"
  rm "$zip"
  ditto -c -k --keepParent "$app" "$zip"
  spctl --assess --type execute --verbose "$app"
else
  echo "warning: no notary credentials; the zip and the dmg are signed but not notarized" >&2
fi

# The dmg holds the stapled app and an Applications link to drag it onto.
dmg="$out/Gridlock-$version.dmg"
dmg_root="$out/dmg"
mkdir -p "$dmg_root"
ditto "$app" "$dmg_root/Gridlock.app"
ln -s /Applications "$dmg_root/Applications"
hdiutil create -volname Gridlock -srcfolder "$dmg_root" -format UDZO -ov -quiet "$dmg"
codesign --sign "$identity" --timestamp "$dmg"
if [[ -n "$notarized" ]]; then
  notarize "$dmg"
  xcrun stapler staple "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi

# The appcast lists only this version: Sparkle needs only the newest item.
feed="$out/feed"
mkdir -p "$feed"
cp "$zip" "$feed/"
if [[ -n "${RELEASE_NOTES:-}" ]]; then
  cp "$RELEASE_NOTES" "$feed/Gridlock-$version.md"
fi
repo="https://github.com/gusfune/gridlock"
# Builds up to 132 (1.1.0) have the bundle ID dev.gridlock.Gridlock, and Sparkle refuses an update with
# another ID. For them the update is informational: Sparkle links to the release to install by hand.
"$sparkle_bin/generate_appcast" --download-url-prefix "$repo/releases/download/v$version/" \
  --embed-release-notes --full-release-notes-url "$repo/releases" --link "$repo/releases/latest" \
  --informational-update-versions "<133" "$feed"
mv "$feed/appcast.xml" "$out/appcast.xml"
# generate_appcast only warns when the app key and the keychain key differ, and leaves the item unsigned.
if ! grep -q 'sparkle:edSignature=' "$out/appcast.xml"; then
  echo "error: appcast.xml has no EdDSA signature; installed copies would reject the update" >&2
  exit 1
fi

sha="$(shasum -a 256 "$zip" | cut -d ' ' -f 1)"
sed -e "s/^  version \".*\"/  version \"$version\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sha\"/" \
  packaging/gridlock.rb > "$out/gridlock.rb"
echo "$zip"
echo "$dmg"
echo "$out/appcast.xml"
echo "sha256 $sha"
