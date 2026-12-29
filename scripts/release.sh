#!/usr/bin/env bash
# Build MenuMote and publish it as a GitHub Release.
#
#   scripts/release.sh 1.0.0            # bump version, build, tag, publish
#   scripts/release.sh 1.0.0 --draft    # same, but leave the release as a draft
#
# Signing:
#   * If a "Developer ID Application" certificate is in your keychain, the app is signed with it,
#     notarized (set NOTARY_PROFILE to a `xcrun notarytool store-credentials` profile name,
#     default "menumote-notary") and stapled, so it opens on any Mac without warnings.
#   * Otherwise it's signed with your Apple Development certificate and users must approve it
#     once in System Settings → Privacy & Security → "Open Anyway".
set -euo pipefail

VERSION="${1:?usage: scripts/release.sh <version> [--draft]}"
DRAFT_FLAG=""; [[ "${2:-}" == "--draft" ]] && DRAFT_FLAG="--draft"
NOTARY_PROFILE="${NOTARY_PROFILE:-menumote-notary}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

[[ -z "$(git status --porcelain)" ]] || { echo "error: commit or stash your changes first" >&2; exit 1; }
git rev-parse "v$VERSION" >/dev/null 2>&1 && { echo "error: tag v$VERSION already exists" >&2; exit 1; }

# Set the version, and raise the build number by one (the first release keeps the one in project.yml).
BUILD="$(sed -nE 's/.*CURRENT_PROJECT_VERSION: "([0-9]+)".*/\1/p' project.yml)"
[[ -n "$(git tag -l 'v*')" ]] && BUILD="$(( BUILD + 1 ))"
sed -i '' -E "s/(MARKETING_VERSION: )\"[^\"]*\"/\1\"$VERSION\"/; s/(CURRENT_PROJECT_VERSION: )\"[^\"]*\"/\1\"$BUILD\"/" project.yml
xcodegen generate --quiet

SIGN_ARGS=()
DEVID="$(security find-identity -v -p codesigning | grep -o '"Developer ID Application[^"]*"' | head -1 | tr -d '"' || true)"
if [[ -n "$DEVID" ]]; then
  echo "▸ Signing with: $DEVID"
  SIGN_ARGS=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$DEVID" "OTHER_CODE_SIGN_FLAGS=--timestamp")
else
  echo "▸ No Developer ID certificate found; using Apple Development signing (not notarized)."
fi

OUT="$ROOT/build/release"
rm -rf "$OUT"
xcodebuild -project MenuMote.xcodeproj -scheme MenuMote -configuration Release \
  -destination "generic/platform=macOS" -derivedDataPath "$OUT/dd" -allowProvisioningUpdates ${SIGN_ARGS[@]+"${SIGN_ARGS[@]}"} build | grep -E "error:|BUILD" || true
APP="$OUT/dd/Build/Products/Release/MenuMote.app"
[[ -d "$APP" ]] || { echo "error: build failed" >&2; exit 1; }
codesign --verify --deep --strict "$APP"
for bin in "$APP/Contents/MacOS/MenuMote" "$APP/Contents/PlugIns/MenuMoteControl.appex/Contents/MacOS/MenuMoteControl"; do
  [[ "$(lipo -archs "$bin")" == *x86_64*arm64* || "$(lipo -archs "$bin")" == *arm64*x86_64* ]] \
    || { echo "error: $bin is not universal ($(lipo -archs "$bin"))" >&2; exit 1; }
done
[[ "$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")" == "$VERSION" ]] \
  || { echo "error: built app version doesn't match $VERSION" >&2; exit 1; }

ZIP="$OUT/MenuMote-$VERSION.zip"
ditto -c -k --keepParent "$APP" "$ZIP"

NOTARIZED=false
if [[ -n "$DEVID" ]]; then
  echo "▸ Notarizing (profile: $NOTARY_PROFILE)…"
  xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm "$ZIP"; ditto -c -k --keepParent "$APP" "$ZIP"
  NOTARIZED=true
fi
SHA="$(shasum -a 256 "$ZIP" | cut -d' ' -f1)"

git add project.yml
git diff --cached --quiet || git commit -m "Release $VERSION" >/dev/null
git tag -a "v$VERSION" -m "MenuMote $VERSION"
git push origin HEAD "v$VERSION"

if $NOTARIZED; then
  INSTALL="Unzip and drag **MenuMote.app** to Applications."
else
  INSTALL="Unzip and drag **MenuMote.app** to Applications. This build isn't notarized yet, so the first time you open it macOS will block it: go to **System Settings → Privacy & Security** and click **Open Anyway**."
fi

NOTES="$(cat <<NOTES_EOF
## Install
$INSTALL

Then open **Control Center → Edit Controls**, add **MenuMote**, and (optionally) drag it into the menu bar.

Requires macOS 26 or later.

**SHA-256** \`$SHA\`
NOTES_EOF
)"
gh release create "v$VERSION" "$ZIP" --title "MenuMote $VERSION" --notes "$NOTES" --generate-notes $DRAFT_FLAG
echo "✓ Released MenuMote $VERSION"
