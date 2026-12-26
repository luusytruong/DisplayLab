<div align="center">

<img src="docs/icon.png" width="128" alt="DisplayLab icon">

# DisplayLab

**A tiny, native, offline menu bar app for sharp HiDPI scaling on macOS.**

Pick exactly how much space your Mac's display shows — beyond the few sizes System Settings offers —
using only macOS's own display mechanisms. No license key, no network, no background helper.

[Download](https://github.com/luusytruong/DisplayLab/releases/latest) · [Build from source](#build-from-source) · [How it works](#how-it-works)

</div>

<p align="center">
  <img src="docs/panel-light.png" width="300" alt="DisplayLab panel, light mode">
  &nbsp;&nbsp;
  <img src="docs/panel-dark.png" width="300" alt="DisplayLab panel, dark mode">
</p>

## Features

- **Smooth scaling** — a Control Center–style slider over every HiDPI "looks like" size, plus five quick-pick sizes.
- **Sharpness readout** — shows the real panel pixels per UI point (2.00 = Retina 2x, pixel-perfect), so you can see how much sharpness each size costs.
- **Extended modes** — writes extra HiDPI sizes into macOS's own display override file (one admin prompt the first time).
- **Keep awake**: stops the Mac from sleeping for a set time or until you turn it off, with the display on or off, and optionally with the lid closed. Stops by itself below 20% battery.
- **Built-in and external displays** — HiDPI where available, 1x otherwise; sizes that don't fill a notched panel are filtered out.
- **Menu bar panel that behaves** — opens on mouse-down, closes when focus leaves or the Space changes, re-anchors under the icon after a resolution change.
- **Global shortcut ⌃⌥⌘D** — opens the panel even when the icon is hidden behind the notch.
- **Launch at login**, light/dark mode, ~1,400 lines of Swift, universal binary (Apple Silicon + Intel).

> Available in English and Vietnamese (follows your macOS language). Translations are welcome: add `Resources/<lang>.lproj/Localizable.strings`.

## Requirements

macOS 14 Sonoma or later, including macOS 26 Tahoe.

## Install

1. Download `DisplayLab-<version>.dmg` from [Releases](https://github.com/luusytruong/DisplayLab/releases/latest) and drag **DisplayLab** to **Applications**.
2. The app is **not notarized** (no paid Apple Developer ID). If macOS blocks the first launch, go to
   **System Settings → Privacy & Security**, click **Open Anyway** and confirm. Only if that button doesn't appear, run in Terminal:
   ```sh
   xattr -dr com.apple.quarantine /Applications/DisplayLab.app
   ```
3. Click the display icon in the menu bar, or press **⌃⌥⌘D**.

Tip: if the icon is hidden behind the notch, ⌘-drag it to the right, next to the clock. DisplayLab remembers the position.

## How it works

DisplayLab uses only public macOS APIs and the system's own display override files — no private frameworks, no SIP changes, no virtual displays:

| Task | Mechanism |
|---|---|
| List display modes | `CGDisplayCopyAllDisplayModes` |
| Switch mode (remembered across reboots) | `CGConfigureDisplayWithDisplayMode` + `CGCompleteDisplayConfiguration(.permanently)` |
| Keep awake | IOKit power assertions (`IOPMAssertionCreateWithName`) |
| Keep running with lid closed | `pmset -a disablesleep`, through a sudoers rule limited to that one setting |
| Add more HiDPI sizes | `scale-resolutions` entries in `/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<vid>/DisplayProductID-<pid>` |

Each `scale-resolutions` entry is the backing size (2× the "looks like" size) as two big-endian 32-bit integers. macOS reads the file when the display is enumerated, so newly added sizes appear after you log out, restart, or reconnect the display.

**Lid closed:** power assertions can't stop lid-close sleep, so this option uses `pmset disablesleep`, which needs root.
The first time, DisplayLab asks for an admin password and adds `/etc/sudoers.d/displaylab-<uid>`, which allows your user to run
only `pmset -a disablesleep 0` and `1` without a password. During a lid-closed session a small shell process waits for the app to
exit and restores lid sleep however that happens. The session also ends below 20% battery or when macOS reports serious
overheating. Don't put the Mac in a bag while it is on.

**Sharpness:** on a panel `N` pixels wide, a "looks like" width `W` gets `N / W` physical pixels per point. Only `W = N / 2` is pixel-perfect; every other size is rendered at 2× and resampled, and text gets fewer real pixels as `W` grows.

## Build from source

Only the Xcode Command Line Tools are needed (`xcode-select --install`).

```sh
git clone https://github.com/luusytruong/DisplayLab.git
cd DisplayLab
./build.sh            # → build/DisplayLab.app (universal, ad-hoc signed)
./build.sh --install  # also copies to /Applications and launches it
scripts/test.sh       # tests the keep-awake feature
scripts/package.sh    # → dist/DisplayLab-<version>.dmg, .zip and SHA256SUMS.txt
```

The icon is drawn in code: `swift scripts/make-icon.swift AppIcon.iconset && iconutil -c icns AppIcon.iconset -o AppIcon.icns`.

## Uninstall

Quit DisplayLab and delete it from Applications. The extra display sizes live in the macOS override file above;
to remove them too (restores macOS's default size list after a restart):

```sh
sudo rm /Library/Displays/Contents/Resources/Overrides/DisplayVendorID-<vid>/DisplayProductID-<pid>
```

If you used **Keep running with lid closed**, remove its permission too: `sudo rm /etc/sudoers.d/displaylab-$(id -u)`.

Back the display file up first if another tool (e.g. BetterDisplay) created it.

## Acknowledgments

The override-plist approach is the same one used by [BetterDisplay](https://github.com/waydabber/BetterDisplay) and
[Crisp](https://github.com/didriksg/Crisp) (MIT), which were helpful references.

## License

[MIT](LICENSE)

---

### Tiếng Việt

DisplayLab là app menu bar nhỏ, chạy offline, giúp chỉnh độ phân giải HiDPI cho màn hình Mac mịn hơn các mức có sẵn
trong System Settings, chỉ dùng cơ chế gốc của macOS. Tải bản cài ở mục [Releases](https://github.com/luusytruong/DisplayLab/releases/latest).
App chưa được Apple notarize: nếu lần đầu mở bị chặn, vào **System Settings → Privacy & Security → Open Anyway**.
Chỉ khi không thấy nút đó mới cần chạy `xattr -dr com.apple.quarantine /Applications/DisplayLab.app`.
