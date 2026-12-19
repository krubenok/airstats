#!/bin/bash
# Package the exact universal bundle tested by CI. Only "sign" needs Apple credentials.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DIST="$ROOT/dist"
DMG="$DIST/AirStats.dmg"
APP="$DIST/AirStats.app"
mkdir -p "$DIST"

verify_app() {
  local bundle="$1"
  plutil -lint "$bundle/Contents/Info.plist"
  local arches
  arches="$(lipo -archs "$bundle/Contents/MacOS/AirStats")"
  [[ " $arches " == *" arm64 "* && " $arches " == *" x86_64 "* ]]
  codesign --verify --strict --deep "$bundle"
}

prepare() {
  local built
  built="$(Scripts/build.sh release --disable-automatic-resolution | tail -n 1)"
  verify_app "$built"
  "$built/Contents/MacOS/AirStats" --render menuBar panel networkDetail sensorsDetail clockDetail \
    --scenario nominal --dark --light --scale 2 --out "$DIST/render"
  ditto -c -k --keepParent "$built" "$DIST/bundle.zip"
  ditto -c -k --keepParent "$built.dSYM" "$DIST/AirStats.dSYM.zip"
}

notarize() {
  local response
  response="$(xcrun notarytool submit "$1" --key "$private_key" \
    --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait --output-format json)"
  printf '%s\n' "$response"
  [[ "$(plutil -extract status raw -o - - <<< "$response")" == Accepted ]]
}

sign_app() {
  local version="$1" plist="$APP/Contents/Info.plist"
  local framework="$APP/Contents/Frameworks/Sparkle.framework"
  local nested="$framework/Versions/B"
  local sign=(codesign --force --options runtime --timestamp --sign "${IDENTITY:?}")
  [[ "$version" =~ ^[0-9]{4}\.[0-9]{4}\.[0-9]+$ ]] || exit 2
  xattr -cr "$APP"
  plutil -replace CFBundleShortVersionString -string "$version" "$plist"
  plutil -replace CFBundleVersion -string "${version/./}" "$plist"
  # Sign from the inside out, preserving the downloader's sandbox entitlement.
  "${sign[@]}" "$nested/XPCServices/Installer.xpc"
  "${sign[@]}" --preserve-metadata=entitlements "$nested/XPCServices/Downloader.xpc"
  "${sign[@]}" "$nested/Autoupdate"
  "${sign[@]}" "$nested/Updater.app"
  "${sign[@]}" "$framework"
  "${sign[@]}" "$APP/Contents/Frameworks/libairstats_agent.dylib"
  "${sign[@]}" "$APP"
  verify_app "$APP"
  ditto -c -k --keepParent "$APP" "$DIST/notarize.zip"
  notarize "$DIST/notarize.zip"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
}

package() {
  dmgbuild -s Scripts/dmg.py -D app="$APP" -D root="$ROOT" AirStats "$DMG"
}

verify_image() (
  local mount
  hdiutil verify "$DMG"
  mount="$(mktemp -d)"
  hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$DMG"
  trap 'hdiutil detach "$mount" && rmdir "$mount"' EXIT
  verify_app "$mount/AirStats.app"
  [[ "$(readlink "$mount/Applications")" == /Applications ]]
  if [[ "$mode" == sign ]]; then
    xcrun stapler validate "$mount/AirStats.app"
    spctl --assess --type execute --verbose "$mount/AirStats.app"
  fi
  (cd "$DIST" && shasum -a 256 AirStats.dmg > AirStats.dmg.sha256)
)

mode="${1:-}"
case "$mode" in
  prepare) prepare; exit ;;
  preview|sign) ;;
  *) echo 'Usage: release.sh prepare | preview | sign YYYY.MMDD.N' >&2; exit 2 ;;
esac

# Never merge a new bundle into a previous build.
[[ ! -e "$APP" && ! -e "$DMG" ]] || { echo "Start with a clean dist/ directory." >&2; exit 1; }
ditto -x -k "$DIST/bundle.zip" "$DIST"
verify_app "$APP"
if [[ "$mode" == sign ]]; then
  umask 077
  private_key="$(mktemp -d)/AuthKey.p8"
  trap 'rm -f "$private_key"; rmdir "$(dirname "$private_key")"' EXIT
  printf '%s\n' "${NOTARY_KEY:?}" > "$private_key"
  unset NOTARY_KEY
  umask 022
  sign_app "${2:?Missing release version}"
fi
package
if [[ "$mode" == sign ]]; then
  codesign --force --timestamp --sign "$IDENTITY" "$DMG"
  codesign --verify --strict "$DMG"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose "$DMG"
fi
verify_image
