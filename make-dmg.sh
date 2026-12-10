#!/bin/bash
# Dağıtım için Developer ID imzalı, kurulabilir DMG üretir.
# Kullanım: ./make-dmg.sh [notarytool keychain profili]
#   Profil verilirse DMG Apple'a noter onayına gönderilir ve onay damgası eklenir (staple).
#   Profil bir kez şöyle kaydedilir: xcrun notarytool store-credentials <profil> --apple-id <e-posta> --team-id <TEAM>
set -euo pipefail
cd "$(dirname "$0")"

PROFILE="${1:-}"
IDENTITY="$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/{print $2; exit}')"
[ -n "$IDENTITY" ] || { echo "Developer ID Application kimliği bulunamadı." >&2; exit 1; }

./build-app.sh "$IDENTITY" >/dev/null
APP="build/Pro Tablet Center.app"
# Dağıtım imzası: hardened runtime + güvenli zaman damgası (noter onayı için şart)
codesign --force --options runtime --timestamp \
  --entitlements Packaging/WacomCompanion.entitlements --sign "$IDENTITY" "$APP"
codesign --verify --strict --deep "$APP"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Packaging/Info.plist)"
DMG="build/Pro Tablet Center $VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Pro Tablet Center" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

if [ -n "$PROFILE" ]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$DMG"
  spctl -a -t open --context context:primary-signature -vv "$DMG"
else
  echo "Not: noter onayı yapılmadı (profil verilmedi). Başka Mac'lerde Gatekeeper ilk açılışta uyarır." >&2
fi
# build/ içindeki günlük kopyayı yine Apple Development ile imzala (bu Mac'teki izinler korunur)
./build-app.sh >/dev/null
echo "Hazır: $PWD/$DMG"
