# ScrpN: scrcpy GUI for Windows

A Windows GUI for [scrcpy](https://github.com/Genymobile/scrcpy): mirror, control and record your Android phone without typing commands.

[فارسی](README.fa.md)

![ScrpN screenshot](docs/screenshot.png)

## Features
- One-click presets: mirroring, audio only, game mode, virtual display, OTG and more
- Smart Composer and Pro Builder for custom scrcpy commands, saved as profiles
- Camera mode and recording
- Wireless ADB, APK install, file transfer (drag and drop), screenshots, diagnostics
- System tray, startup shortcut, colour themes, English and Persian

## Requirements
- Windows 10 or 11
- 64-bit Windows and internet on first run (to download scrcpy)
- An Android phone with USB debugging enabled (audio needs Android 11+, camera mode 12+)

## Install
1. Download ScrpN from this repository's **Releases** page.
2. Extract it into a new folder.
3. Double-click `_Run_ScrpN.bat` and accept the scrcpy download.

## First use
1. On the phone, enable **Developer options**, then **USB debugging**.
2. Connect by USB and accept the prompt on the phone.
3. Press **Refresh**, then click a preset.

**Wi-Fi:** with USB connected, open **Wireless & ADB**, enable Wi-Fi mode, unplug, then connect. Use a network you trust.

## Troubleshooting
| Problem | Fix |
|---|---|
| `scrcpy.exe was not found` | Restart ScrpN and accept the download |
| Device is `unauthorized` | Accept the USB debugging prompt on the phone |
| No device listed | Try another cable or restart the ADB server |
| Stream closes at once | Read the error in the Activity Log |

## Credits
ScrpN GUI © SSTRPN. It is an independent project built on scrcpy by Genymobile / Romain Vimont (Apache-2.0), and is not affiliated with them. scrcpy is not included in this repository.
