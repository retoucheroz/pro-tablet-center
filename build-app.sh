#!/bin/bash
# Pro Tablet Center.app paketini derler ve imzalar.
# Kullanım: ./build-app.sh [imza kimliği]   (varsayılan: ilk "Apple Development" kimliği)
# Sabit bir imza kimliği, yeniden derlemelerde macOS izinlerinin (Erişilebilirlik) korunmasını sağlar.
set -euo pipefail
cd "$(dirname "$0")"

IDENTITY="${1:-$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2; exit}')}"
APP="build/Pro Tablet Center.app"

swift build -c release
BIN="$(swift build -c release --show-bin-path)/WacomCompanion"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/WacomCompanion"
cp Packaging/Info.plist "$APP/Contents/Info.plist"
cp Packaging/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# 3D modeller (Models3D/*.usdz; Blender kaynakları Models3D/*.blend)
if ls Models3D/*.usdz >/dev/null 2>&1; then
  mkdir -p "$APP/Contents/Resources/Models3D"
  cp Models3D/*.usdz "$APP/Contents/Resources/Models3D/"
fi
# Photoshop köprüsü UXP eklentisi (UXP Developer Tool ile yüklenir)
rm -rf "$APP/Contents/Resources/PhotoshopPlugin"
cp -R PhotoshopPlugin "$APP/Contents/Resources/PhotoshopPlugin"
# Diller (Türkçe kaynak, İngilizce çeviri): Localization/gen.py ile üretilir
python3 Localization/gen.py >/dev/null
cp -R Localization/en.lproj Localization/tr.lproj "$APP/Contents/Resources/"

if [ -n "$IDENTITY" ]; then
  codesign --force --options runtime --timestamp=none \
    --entitlements Packaging/WacomCompanion.entitlements --sign "$IDENTITY" "$APP"
else
  echo "Uyarı: imza kimliği bulunamadı, ad-hoc imzalanıyor (izinler her derlemede yeniden istenir)." >&2
  codesign --force --entitlements Packaging/WacomCompanion.entitlements --sign - "$APP"
fi
codesign --verify --strict "$APP"
echo "Hazır: $PWD/$APP"
