<div align="center">

<img src="docs/media/showcase.gif" alt="Pro Tablet Center: 3D tablet and pen drawing a stroke" width="720">

# Pro Tablet Center

**A free, open-source macOS companion for Wacom® pen tablets.**
Per-app pressure curves, stroke stabilization (StreamLine-style), tilt actions, radial menus,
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
| **Live 3D pen and tilt actions** | **Stroke stabilization** |
| ![Live 3D pen showing tilt, with tilt actions](docs/images/live-pen-tilt.jpg) | ![Stabilization methods](docs/images/stabilization.jpg) |
| **Aspect-correct mapping** | |
| ![Mapping across two displays](docs/images/mapping.jpg) | |

<details><summary>MIDI / OSC output</summary>

![MIDI and OSC output settings](docs/images/midi-osc.jpg)
</details>

A 1280×720 MP4 of the 3D clip is in [`docs/media/showcase.mp4`](docs/media/showcase.mp4).

## Features

### Not in the Wacom driver

**Pen and strokes**
- **Per-app pressure curves:** a Bézier curve with input threshold, full-pressure point and output range. The profile switches automatically with the front app.
- **Stroke stabilization in any app:** five methods (StreamLine, Stabilizer, Motion filter, Pulled string, speed-adaptive 1€), each with a strength setting, plus pressure smoothing that leaves no tail when the pen lifts. It works in Photoshop, Capture One, browsers and everything else. You get a warning in apps that already smooth strokes (Photoshop, Krita, Clip Studio, Illustrator). The method and strength can also be switched from the radial menu.
- **Tilt actions:** tilt the pen firmly left, right, forward or back and hold it briefly to run any action: a shortcut, a macro, the next tool, undo and so on. You set the angle threshold and hold time, and choose whether it works only while hovering.
- **Tilt shading:** laying the pen down raises the output pressure, like shading with the side of a pencil, in apps that ignore tilt.
- **Live 3D pen:** a 3D pen moves over a model of your tablet in real time, showing position, tilt (X/Y and angle) and pressure.
- **Live pressure check:** shows raw pressure, curve output and the pressure the drawing app actually receives, side by side.
- **Test area:** draws pressure as width and tilt as color. With a stabilizer on, it shows your hand's path next to the smoothed path the app receives.

**Keys and dials**
- **Three actions per key:** tap, double-tap and press-and-hold, set per app and per layer. There are 3 layers per profile.
- **Hold-while-pressed modifiers:** keep ⌥ (sample), Space (hand tool) or ⌃⌥ (brush size and hardness) held for as long as an ExpressKey is down. The Wacom driver sends a single keystroke.
- **Dial acceleration:** turning faster multiplies the steps.
- **Tool cycle on a dial:** each dial click selects the next tool in the front app and shows the tool name next to the cursor. Ready-made lists for Photoshop, Illustrator, Krita and Clip Studio.
- **Macros:** shortcuts, Unicode text (layout-independent), waits, app commands and Shortcuts.app steps.
- **System actions:** open an app or URL, media keys, mouse clicks and scrolling, screenshots, screen lock, Spotlight, Mission Control, AppleScript, sticky modifiers (adds ⇧⌃⌥⌘ to pen events) and pen/mouse mode.
- **Palm protection:** ExpressKey and dial presses are ignored while the pen touches the tablet. A "pen only" switch locks all keys at once.
- **On-screen key map** (`⌃⌥⌘H`): a small panel shows what every key does in the front app and lights up the key you press. It can be pinned.

**For retouchers**
- **Air scroll:** hold a side button and move the pen above the tablet to scroll. The cursor stays put. Wacom's scroll needs the tip on the surface.
- **Brush size with the side button:** hold the button and drag. In Photoshop, horizontal movement changes size and vertical changes hardness. A press without a drag still clicks.
- **Dodge & burn:** a dial changes flow or opacity in 5% steps and shows the value at the cursor. Includes a ready-made Dodge & Burn radial menu.
- **Photoshop bridge (optional):** a UXP panel (`PhotoshopPlugin/`) reports the active tool's real opacity and flow and the current layer, so dial steps start from the real value.

**Radial menu**
- Up to 8 slices that open at the pen tip without taking focus from your app. Slices can hold submenus, macros, app commands and MIDI/OSC actions.
- Templates: General, Stabilizer, Photoshop and Dodge & Burn.

**Mapping**
- **Window lock** (`⌃⌥⌘W`): the tablet covers only the front window.
- **Region** (`⌃⌥⌘B`): drag a rectangle on screen and the whole tablet maps to it.
- **Precision zoom** (`⌃⌥⌘F`): one third of the screen around the cursor fills the tablet. Press again to return.
- **Cycle** (`⌃⌥⌘M`): all displays → each display → front window.
- **Back to Wacom's area:** restores the mapping you had before the app changed it.
- **Monitor-lock fix:** when Wacom Center locks mapping to a single monitor, other choices stop applying. Pro Tablet Center clears that lock for you.

**Creative tools and tracking**
- **MIDI / OSC output:** a virtual MIDI source named "Pro Tablet Center" and OSC over UDP for pressure, tilt and position, plus a note on pen touch. Use the pen as a controller in Ableton, Logic, Max or TouchDesigner.
- **Motion recording:** records a stroke with its pressure and tilt, then replays it from a key. Playback scales to the current window, display or desktop, and stops as soon as the real pen moves.
- **Usage statistics:** pen time, strokes and stroke length per app, a 14-day chart, and your most-used keys and actions. Stored only on your Mac.

**Reliability and maintenance**
- **Pressure watchdog:** detects when the pen touches the surface but no pressure arrives (common after sleep) and restarts the driver automatically.
- **Connection guard:** warns when the driver loses the tablet and restarts it with one click.
- **Automatic backups:** taken whenever Wacom settings, the driver or macOS change. The last 10 are kept, together with the app's own settings.
- **Works without Wacom Center:** profiles, every setting and backups only need the driver.
- **USB and Bluetooth in sync:** settings are written to both connection records of the same tablet.
- **Driver check and diagnostics:** an 8-point driver check, and a diagnostics zip with settings, the device registry and the last hour of Wacom logs.
- **Left-handed cursor:** the system arrow is mirrored to point right.
- **Interactive 3D device view:** the connected tablet and pen are detected automatically (16 tablets and displays, 9 pens). Click a key, ring or dial on the model to zoom in and edit it.

### Better than in Wacom Center
- **Keep proportions on by default:** the tablet area is cropped to the target's shape, so circles stay round, also for window and region mapping. Wacom stretches the tablet across all displays.
- **Mapping page:** draws your monitors at real size and position and links the screen area to the tablet area. You draw a custom tablet area right on the tablet picture.
- **Display toggle with the front window:** Wacom cycles only through monitors. Here the front window can be part of the cycle, and you choose the targets and their order.
- **Faster changes:** most key, dial, pen-button and tablet settings take effect in about 0.2 s without restarting the driver. Edits to Wacom's preference file are batched into one write, preceded by a backup and verified afterward.
- **App profiles without Wacom Center:** add and remove profiles directly. Removing one restores the preference file exactly as it was.
- **Backups:** the same format and location as Wacom Center, plus rename, import, move to Trash, automatic backups before restore and reset, and "import from Wacom Center".
- **Driver installer:** picks the newest driver for your tablet and macOS from Wacom's own update feed. Before installing, it verifies the file, Wacom's signature and Apple notarization. It detects the tablet even before a driver is installed.
- **Device names:** rename the tablet and pen; the name is written to both the USB and the Bluetooth record.
- **Pen-friendly UI:** wide scroll handles for pen use, advanced settings in a side panel, and an English/Turkish switch.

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
2. Download **`Pro-Tablet-Center-<version>.dmg`** from [Releases](../../releases/latest), open it and drag the app onto **Applications**. A `.zip` with the same app is there too.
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

**Wacom sürücüsünde olmayanlar:**
- **Kalem:**
  - uygulamaya özel basınç eğrisi
  - her uygulamada çizgi sabitleme (5 yöntem) ve basınç yumuşatma
  - **eğim eylemleri:** kalemi bir yöne eğip tutunca kısayol ya da makro çalışır
  - eğimle gölgeleme
  - canlı 3D kalem ve basınç ölçümü
- **Tuşlar:**
  - kısa, çift ve uzun basış; 3 katman
  - basılıyken ⌥, Boşluk ya da ⌃⌥ tutma
  - kadran ivmesi ve kadranla araç değiştirme
  - makro ve sistem eylemleri
  - avuç içi koruması
  - ekranda tuş haritası (`⌃⌥⌘H`)
- **Retouch:** havada kaydırma, yan düğmeyle fırça boyutu ve sertliği, kadranla %5 adımlı dodge & burn, Photoshop köprüsü
- **Eşleme ve menü:**
  - kalem ucunda radyal menü
  - pencereye kilitleme, bölge seçme, hassas yakınlaştırma
  - Wacom'un monitör kilidini çözme
- **Diğer:**
  - MIDI/OSC çıkışı
  - hareket kaydı ve oynatma
  - kullanım istatistikleri
  - basınç bekçisi (uykudan sonra sürücüyü kendiliğinden yeniden başlatır)
  - bağlantı koruması
  - otomatik yedek
  - Wacom Center olmadan çalışma
  - USB ve Bluetooth kayıtlarını eşitleme
  - solak imleci

**Wacom Center'dakinden daha iyi olanlar:**
- oranı koruyan eşleme (varsayılan açık)
- gerçek ölçülü monitör çizimi
- öndeki pencereyi de içeren ekran değiştirme
- yaklaşık 0,2 saniyede uygulanan ayarlar
- Wacom Center'sız profil yönetimi
- gelişmiş yedekleme
- imzası doğrulanan sürücü kurulumu
- Türkçe ve İngilizce arayüz

**Desteklenen cihazlar:** Intuos Pro 2025 (PTK-470/670/870), Intuos Pro 2017 (PTH-460/660/860), Intuos (CTL-4100/6100), One by Wacom (CTL-472/672), Cintiq 16/22, Cintiq Pro 16/22, Movink 13 ve Wacom One 13 için 3D model ve tuş düzeni var. Kalemler: Pro Pen 3, Pro Pen 2, Pro Pen slim, Pro Pen 3D, Pen 4K, Art Pen ve Airbrush. Uçtan uca yalnız **Intuos Pro M (PTK-670) + Pro Pen 3** ile test edildi. Diğer modellerden gelecek geri bildirim çok değerli.

**Kurulum:** [Releases](../../releases/latest) sayfasından `.dmg` dosyasını indirin, açın ve uygulamayı Uygulamalar klasörüne sürükleyin. Uygulama Apple noter onaylı olmadığı için ilk açılışta sağ tıklayıp **Aç**'ı seçin. macOS 15 ve sonrasında **Sistem Ayarları › Gizlilik ve Güvenlik › Yine de Aç** adımını izleyin. Ardından Erişilebilirlik ve Otomasyon izinlerini verin. Kaynaktan derlemek için `./build-app.sh` yeterlidir.

Hata ve cihaz bildirimlerini [Issues](../../issues) sayfasından Türkçe de yazabilirsiniz.
