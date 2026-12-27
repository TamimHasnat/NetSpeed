<p align="center"><img src="docs/icon.png" width="120" alt="NetSpeed icon"></p>
<h1 align="center">NetSpeed</h1>
<p align="center">Internet speed where you can see it, and a light system monitor with a careful cleaner. For macOS and Windows.</p>

## Download

| System | Download | Needs |
|---|---|---|
| macOS | [NetSpeed-macOS.zip](https://github.com/TamimHasnat/NetSpeed/releases/latest/download/NetSpeed-macOS.zip) | macOS 15 or later, Apple silicon or Intel |
| Windows | [NetSpeed-Windows.zip](https://github.com/TamimHasnat/NetSpeed/releases/latest/download/NetSpeed-Windows.zip) | Windows 10 or 11 |

**First launch on macOS.** Unzip and move NetSpeed to Applications. The app isn't notarized by Apple, so macOS
blocks it the first time: open it once, then go to System Settings, Privacy & Security, and choose **Open Anyway**.

**First launch on Windows.** Unzip anywhere and run `NetSpeed.exe`. The app isn't code signed, so SmartScreen may
warn you: choose **More info**, then **Run anyway**.

**Updates:** NetSpeed asks GitHub for a newer build shortly after it starts and every few hours, and asks you before installing it. You can turn that off in Settings, or check by hand from the right-click menu.

If you'd rather not trust a download, build it yourself from this source.

## Screenshots

| | |
|---|---|
| ![Menu bar panel](docs/mac-menu.png) | ![Full view](docs/mac-overview.png) |
| ![This Mac](docs/mac-thismac.png) | |
| ![Screen time](docs/mac-screentime.png) | ![Light mode](docs/mac-light.png) |
| ![Cleaner](docs/mac-cleaner.png) | ![Settings](docs/mac-settings.png) |
| ![GPU](docs/mac-gpu.png) | |

### Windows

| | |
|---|---|
| ![Windows overview](docs/windows-overview.png) | ![This PC](docs/windows-thispc.png) |
| ![Windows screen time](docs/windows-screentime.png) | |
| ![Windows cleaner](docs/windows-cleaner.png) | ![Windows settings](docs/windows-settings.png) |
| ![Windows light mode](docs/windows-light.png) | ![Windows settings, light](docs/windows-settings-light.png) |

Screenshots use sample apps and addresses.

## What it does

| | macOS | Windows |
|---|---|---|
| Live speed | Menu bar | Floating widget and tray |
| Quick look and menu | Click for a compact panel, right-click for a menu | Double-click the widget for the dashboard, right-click for a menu |
| Choose what the bar shows (speed, CPU, memory, GPU, storage) | Yes, plus country flag | Yes |
| Processor, memory, storage | Yes | Yes |
| This Mac / This PC: device name, per-core load, memory, graphics, drives, model | Yes | Yes |
| Device IP, router, public IP, country | Yes | Yes |
| Speed test | Apple's `networkQuality` | Cloudflare |
| Screen time by app, hour and day | Yes | Yes |
| GPU page | Device, renderer, tiler, memory, displays | 3D load and dedicated memory |
| Close or force quit apps | Yes | Yes |
| Temporary file cleaner | Caches, temp files, old logs | Temp folders, crash dumps |
| Free up memory | Empties the file cache (`purge`) | Trims idle working sets |
| Light and dark, open at login | Yes | Yes |

## The cleaner is cautious on purpose

- It only looks in temporary and cache folders. Documents, downloads, photos and settings are never scanned.
- Only files that haven't changed for a number of days (you choose) are listed.
- Files in use are skipped. On macOS, running apps' folders and Apple's own caches are skipped too.
- Nothing is removed until you press Clean, and removed files go to the Trash or Recycle Bin.

"Free up memory" never closes an app. Don't expect it to make a computer faster; modern systems manage memory well.

## Privacy

No analytics, no accounts. Screen time is counted by NetSpeed itself, kept on your computer for 30 days, and can be
turned off or deleted. The only network requests are:

- `cloudflare.com/cdn-cgi/trace` for your public IP and country (can be turned off in Settings)
- the speed test, only when you start it. It can transfer hundreds of MB or more.

## Build it yourself

```sh
# macOS (needs: xcode-select --install)
./mac/Scripts/build.sh install

# Windows (needs the .NET SDK)
dotnet build windows/NetSpeed.csproj -c Release
```

## License

MIT
