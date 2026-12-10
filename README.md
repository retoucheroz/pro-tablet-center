<div align="center">

<img src="docs/media/showcase.gif" alt="Pro Tablet Center: 3D tablet and pen drawing a stroke" width="720">

# Pro Tablet Center

**A free, open-source macOS companion for Wacom® pen tablets.**
Per-app pressure curves, stroke stabilization (StreamLine-style), radial menus,
ExpressKey layers and macros, aspect-correct mapping and MIDI/OSC output, all in an interactive 3D view of your tablet.

[Download](../../releases/latest) · [Features](#features) · [Supported devices](#supported-devices) · [Build](#build-from-source) · [Türkçe](#türkçe)

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple) ![Swift 5.10](https://img.shields.io/badge/Swift-5.10-orange?logo=swift) ![License: MIT](https://img.shields.io/badge/License-MIT-blue)

</div>

> [!IMPORTANT]
> **Unofficial project.** Pro Tablet Center is not made, endorsed or supported by Wacom Co., Ltd.
> Wacom, Intuos, Cintiq and related names are trademarks of Wacom Co., Ltd., used here only to say which hardware this app works with.
> It runs **alongside** the official Wacom driver and needs it installed.

## Why

The official driver covers the basics, but artists and retouchers keep asking for things it does not do:
a different pressure curve per app, a stabilizer that works in every app, a radial menu at the pen tip,
more than one meaning per ExpressKey, or a mapping that keeps circles round on an ultrawide monitor.
Pro Tablet Center adds those on top of the driver without replacing it.

## Screenshots

| Overview | Pen and keys |
|---|---|
| ![Overview: 3D tablet and feature cards](docs/images/overview.jpg) | ![Pen and keys: 3D tablet with settings panel](docs/images/pen-keys.jpg) |
| **Stroke stabilization** | **Aspect-correct mapping** |
| ![Stabilization methods](docs/images/stabilization.jpg) | ![Mapping across two displays](docs/images/mapping.jpg) |

<details><summary>MIDI / OSC output</summary>

![MIDI and OSC output settings](docs/images/midi-osc.jpg)
</details>

A 1280×720 MP4 of the 3D clip is in [`docs/media/showcase.mp4`](docs/media/showcase.mp4).

## Features

**Pen**
- **Per-app pressure curves:** a Bézier curve with input threshold, full-pressure point and output range. The profile switches automatically with the front app.
- **Stroke stabilization in any app:** StreamLine (time-based), Stabilizer (speed-adaptive), Motion filter, Lazy-string and a 1€ speed-adaptive filter, plus pressure smoothing. Works in Photoshop, Capture One, browsers and everything else.
- **Air scroll and brush size with the side button:** hold a pen button and move to scroll, or drag to resize the brush in Photoshop.
- **Live 3D pen:** shows tilt and pressure as you work, with a test area that draws pressure as width and tilt as color.

**ExpressKeys, rings and dials**
- **Rules per app and per layer:** each key can have a different action for press, double-press and long-press. Three layers per profile. Dial acceleration.
- **Actions:** shortcuts, Unicode text, macros, Shortcuts.app shortcuts, radial menus and app commands. Keys you do not override keep their Wacom assignment.
- **Wacom's own settings:** write ExpressKey/dial assignments, tip feel, button functions and orientation to the driver's preferences, with an automatic backup first and a read-back check afterward.

**Radial menu**
- Up to 8 slices at the pen tip, with submenus and macros. It never takes focus from the app you are working in.
- Templates for Photoshop, Dodge & Burn and stabilizer presets.

**Mapping**
- Map to all displays, one display, the **active window** or a **dragged region**, or use a precision mode (one third of the screen).
- **Keep aspect ratio:** crops the tablet area so a circle stays a circle, even on a 34" ultrawide.

**More**
- **MIDI / OSC output:** a virtual MIDI source named "Pro Tablet Center" and OSC over UDP for pressure, tilt and position. Use the pen as a controller in Ableton, Logic, Max or TouchDesigner.
- **Usage statistics:** pen time, strokes and the keys you press most, kept only on your Mac.
- **Driver helper:** detects your tablet, picks the right driver from Wacom's own update feed and verifies Wacom's signature before installing.
- **Backups:** the same format as Wacom Center, with restore, rename, import and reset.
- **Photoshop bridge (optional):** a UXP panel (`PhotoshopPlugin/`) that lets dials set opacity and flow to exact values.
- **English and Turkish UI.**

## Supported devices

Every function runs through the official Wacom driver, so any tablet that driver supports gets the pen, curve, stabilizer, radial menu and mapping features.
The 3D view and the per-key layouts are modelled for the devices below. Other devices fall back to the Intuos Pro M model.

| Family | Models | 3D controls |
|---|---|---|
| **Intuos Pro (2025)** | PTK-470 S, **PTK-670 M** ✅, PTK-870 L | Key rings and dials |
| **Intuos Pro (2017)** | PTH-460 S, PTH-660 M, PTH-860 L (PTH-x51 shown as these) | 6 or 8 ExpressKeys and Touch Ring |
| **Intuos** | CTL-4100 S, CTL-6100 M (incl. Bluetooth) | 4 ExpressKeys |
| **One by Wacom** | CTL-472 S, CTL-672 M | none |
| **Cintiq / pen displays** | Cintiq 16 (DTK-1660), Cintiq 22 (DTK-2260), Cintiq Pro 16 (DTH-167), Cintiq Pro 22 (DTH-227), Movink 13 (DTH-135), Wacom One 13 (DTC-133) | body and screen |

**Pens:** Pro Pen 3 ✅, Pro Pen 2, Pro Pen slim, Pro Pen 3D, Pen 4K, One by Wacom pen, Wacom One pen, Art Pen and Airbrush. The model shown follows the pen in use.

✅ = tested end to end on real hardware (Intuos Pro M PTK-670 with Pro Pen 3, driver 6.4.15-2, macOS 15).
The other models are built from published dimensions and [libwacom](https://github.com/linuxwacom/libwacom) layouts and are **not yet verified on real hardware**.
Reports are very welcome: please open a [device report](../../issues/new?template=device_report.yml).

## Install

1. Install the [official Wacom driver](https://www.wacom.com/support/product-support/drivers) (6.4.x) if you do not have it.
2. Download `Pro-Tablet-Center-<version>.zip` from [Releases](../../releases/latest), unzip it and move the app to **Applications**.
3. The build is **not notarized** by Apple. The first time, right-click the app and choose **Open**, then **Open** again.
   On macOS 15 and later, go to **System Settings › Privacy & Security** and click **Open Anyway**.
4. Grant the permissions it asks for:
   - **Accessibility:** needed to adjust pen events (curves, stabilizer, keys).
   - **Automation › Wacom Tablet:** needed to change the pen mapping.
   - **"Access data from other apps":** asked once, only when you read or write Wacom's own settings.

It lives in the menu bar. Double-click the menu bar icon to open the main window.

> [!NOTE]
> Because the release is ad-hoc signed, macOS may ask for Accessibility again after each update.
> Building it yourself with your own signing identity avoids that.

## Build from source

Requirements: macOS 14+, Xcode 16 or the Swift 5.10+ toolchain, Python 3.

```bash
git clone https://github.com/retoucheroz/pro-tablet-center.git
cd pro-tablet-center
swift test                 # core logic tests
./build-app.sh             # -> build/Pro Tablet Center.app
open "build/Pro Tablet Center.app"
```

`build-app.sh` signs with the first *Apple Development* identity in your keychain, or ad-hoc (`-`) if there is none.
You can pass an identity explicitly with `./build-app.sh "Apple Development: …"`.
A stable identity keeps macOS permissions across rebuilds.
`make-dmg.sh [notary-profile]` builds a Developer ID signed and optionally notarized DMG, if you have a Developer ID certificate.

**3D models.** `Models3D/*.usdz` are generated by headless Blender scripts and committed, so building does not need Blender.
To regenerate them: `blender -b -P Models3D/build_device.py -- --all` (PTK-670 and Pro Pen 3 have their own `build_ptk670.py` and `build_propen3.py`).
The README clip is rendered with `Tools/render_showcase.py`.

## How it works

- An **active event tap** rewrites tablet pressure and position before apps see them. The pipeline is verified end to end: in a 60-second test, all 1327 pressure events an app received matched the curve output.
- Mapping uses the Wacom driver's **undocumented Apple Event interface** (`Smap`/`Tmap`). Every write is read back and verified.
- ExpressKey rules act only on keystrokes coming from Wacom's driver process, so your real keyboard is never touched.
- Wacom preference edits are byte-preserving, and each one is preceded by an automatic backup.

Code layout: `Sources/CompanionCore` holds UI-free logic (curves, smoothing, profiles, device catalog; unit-tested). `Sources/WacomCompanion` is the SwiftUI/AppKit app.
Settings are stored in `~/Library/Application Support/WacomCompanion/`. The internal target and bundle ID keep the project's original name.

## Limitations

- Smoothing changes mouse-drag events and the tablet coordinates. The rare apps that read raw `tabletPointer` events only see the unsmoothed position.
- The Wacom Apple Event interface is undocumented. A driver update could break mapping changes, but the pen pipeline would keep working.
- Window and region mappings are fixed when you set them and do not follow a window that moves.
- Key names for the 2017 Intuos Pro and Intuos ExpressKeys are inferred from the driver and have not been confirmed on those tablets.

## Contributing

Bug reports, device reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).
Testing on a tablet other than the PTK-670 is the most useful contribution right now.

## License

[MIT](LICENSE) © 2026 Özgür Kılıç

---

## Türkçe

**Pro Tablet Center**, Wacom kalem tabletleri için ücretsiz ve açık kaynak bir macOS yardımcı uygulamasıdır. Resmî Wacom sürücüsünün **yanında** çalışır, onun yerini almaz. Wacom ile bağlantısı yoktur. "Wacom" ve model adları yalnızca hangi donanımla çalıştığını belirtmek için kullanılır.

**Neler yapar:**
- Uygulamaya özel basınç eğrisi
- Her uygulamada çizgi sabitleme (StreamLine, Sabitleme, Hareket filtresi, İp çekme, 1€) ve basınç yumuşatma
- Kalem ucunda açılan radyal menü
- ExpressKey ve kadranlar için uygulama ve katman bazlı kurallar: kısa basış, çift basış, basılı tutma ve makro
- Oranı koruyan ekran eşleme: aktif pencere, seçilen bölge ve hassas mod
- MIDI/OSC çıkışı ve kullanım istatistikleri
- Sürücü kurulum yardımcısı, yedekleme ve geri yükleme
- Türkçe ve İngilizce arayüz

**Desteklenen cihazlar:** Intuos Pro 2025 (PTK-470/670/870), Intuos Pro 2017 (PTH-460/660/860), Intuos (CTL-4100/6100), One by Wacom (CTL-472/672), Cintiq 16/22, Cintiq Pro 16/22, Movink 13 ve Wacom One 13 için 3D model ve tuş düzeni var. Kalemler: Pro Pen 3, Pro Pen 2, Pro Pen slim, Pro Pen 3D, Pen 4K, Art Pen ve Airbrush. Uçtan uca yalnız **Intuos Pro M (PTK-670) + Pro Pen 3** ile test edildi. Diğer modellerden gelecek geri bildirim çok değerli.

**Kurulum:** [Releases](../../releases/latest) sayfasından zip dosyasını indirip uygulamayı Uygulamalar klasörüne taşıyın. Uygulama Apple noter onaylı olmadığı için ilk açılışta sağ tıklayıp **Aç**'ı seçin. macOS 15 ve sonrasında **Sistem Ayarları › Gizlilik ve Güvenlik › Yine de Aç** adımını izleyin. Ardından Erişilebilirlik ve Otomasyon izinlerini verin. Kaynaktan derlemek için `./build-app.sh` yeterlidir.

Hata ve cihaz bildirimlerini [Issues](../../issues) sayfasından Türkçe de yazabilirsiniz.
