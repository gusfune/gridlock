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
#   SIGN_IDENTITY     Code signing identity. Default: "Developer ID Application".
#   TEAM_ID           Apple team ID of the identity. Required.
#   NOTARY_PROFILE    notarytool keychain profile . Or the three App Store Connect API key variables:
#   NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER_ID
#   Without notary credentials the script signs but does not notarize, and says so.
#
# Output in .build/release: Gridlock-<version>.zip and gridlock.rb, the cask with the version and
# the SHA-256 of the zip filled in.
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
identity="${SIGN_IDENTITY:-Developer ID Application}"
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/.build/release"
derived="$out/derived"
app="$derived/Build/Products/Release/Gridlock.app"
zip="$out/Gridlock-$version.zip"

cd "$root"
rm -rf "$out"
mkdir -p "$out"
xcodegen generate --quiet
# The command-line settings override Config/Signing.xcconfig and Config/Local.xcconfig.
xcodebuild -project Gridlock.xcodeproj -scheme Gridlock -configuration Release \
  -derivedDataPath "$derived" -quiet \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" DEVELOPMENT_TEAM="$team" \
  OTHER_CODE_SIGN_FLAGS="--timestamp" MARKETING_VERSION="$number" VERSION_LABEL="$label" \
  build
codesign --verify --strict --deep "$app"
codesign --display --verbose=2 "$app" 2>&1 | grep -E "^(Authority|TeamIdentifier|Runtime)" || true

ditto -c -k --keepParent "$app" "$zip"
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait
elif [[ -n "${NOTARY_KEY_PATH:-}" ]]; then
  xcrun notarytool submit "$zip" --key "$NOTARY_KEY_PATH" --key-id "${NOTARY_KEY_ID:?}" \
    --issuer "${NOTARY_ISSUER_ID:?}" --wait
else
  echo "warning: no notary credentials; the zip is signed but not notarized" >&2
fi
if [[ -n "${NOTARY_PROFILE:-}${NOTARY_KEY_PATH:-}" ]]; then
  # The ticket is stapled to the app, so the zip is made again after the staple.
  xcrun stapler staple "$app"
  rm "$zip"
  ditto -c -k --keepParent "$app" "$zip"
  spctl --assess --type execute --verbose "$app"
fi

sha="$(shasum -a 256 "$zip" | cut -d ' ' -f 1)"
sed -e "s/^  version \".*\"/  version \"$version\"/" -e "s/^  sha256 \".*\"/  sha256 \"$sha\"/" \
  packaging/gridlock.rb > "$out/gridlock.rb"
echo "$zip"
echo "sha256 $sha"
