# LowTide

A free, open source Mac app that shows what fills your storage and memory, and cleans up without losing anything you need.

**Website: [lowtide-ey5.pages.dev](https://lowtide-ey5.pages.dev/)**

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/overview-dark.jpg">
  <img alt="The Overview screen. Used space is drawn as water, with a dashed line showing how far it drops after a cleanup." src="docs/images/overview-light.jpg">
</picture>

> **Early version.** Every feature is built and tested on pretend Macs, but few people have used LowTide on a real one yet. Keep a backup, and please report what goes wrong.

## Why LowTide

Your disk fills up like a rising tide. LowTide shows how high the water is, why it rose, and how far it can safely drop.

- **See what grew.** LowTide notes the size of everything once a day, so it can show what got bigger and when your disk will be full.
- **Undo a cleanup.** Cleaned files wait in the Trash for 7 days, and one click puts them back where they were.
- **Know what you're removing.** Every item says what it is and whether it comes back by itself.
- **Get the space it promises.** Files that share their space with a copy only count when that space really comes back. Afterwards, a receipt shows what was measured.
- **Follow memory for days, not seconds.** Find the app that slowly uses more and more.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/storage-map-dark.jpg">
  <img alt="The storage map. Every folder is a piece of sea glass, and a bigger piece is a bigger folder." src="docs/images/storage-map-light.jpg">
</picture>

## Features

| Screen | What it does |
| --- | --- |
| Overview | Free space, a few things worth fixing first, live readings and a security check |
| Storage | A map of the whole disk, what grew, and large or old files |
| Cleanup | Caches, logs, old installers, leftovers from deleted apps, duplicates, similar photos, iCloud copies and browser data |
| Developer and AI | Xcode build files, simulators, Android, Docker, package downloads, old project folders and AI models |
| Apps | Uninstall apps with their files, find unused apps, update apps and manage startup items |
| Performance | Live readings, memory history for each app, and a way to quit heavy apps |
| History | Every cleanup, with a button to put it back, and folders LowTide must never touch |
| Menu bar | A small panel with live readings |

The app looks like a small beach, and the more space is free, the more of it you see. If you like it plain, turn off **Beach theme** in Settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/beach-dark.jpg">
  <img alt="The sea on a disk with more free space. Sand comes out of the water, with a palm on it, and half a coconut floats by." src="docs/images/beach-light.jpg">
</picture>

[The full list](docs/FEATURES.md) also says how each feature is tested, and what hasn't been tried on a real Mac yet.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/cleanup-dark.jpg">
  <img alt="The Cleanup screen. Each group says what it is, what happens when you remove it, and whether it comes back by itself." src="docs/images/cleanup-light.jpg">
</picture>

## Safety rules

1. Clean only from a fixed list of places, one list for each kind of file. Anything else is refused.
2. Check every item again right before it moves. It has to be the same, unchanged item the scan found, its app has to be closed, and it can't be in a folder you protect.
3. Use the Trash first, and keep a record so a cleanup can be undone, even after a crash.
4. Ask separately about anything that can't go to the Trash.
5. Never touch the files behind your passwords, photo library, mail, messages, phone backups and version history.

These rules live in one file, [`SafetyGuard.swift`](Engine/Clean/SafetyGuard.swift), and only [`Cleaner.swift`](Engine/Clean/Cleaner.swift) may move or remove files.

## Privacy

LowTide has no account, ads or tracking, and your files never leave your Mac. It only goes online to look for app updates, and only after you ask for that once. It then asks Apple about your App Store apps, asks other apps' own update addresses, and downloads Homebrew's public list of apps.

## Get started

1. Download [LowTide.dmg](https://github.com/itsme-shashank/LowTide/releases/latest/download/LowTide.dmg), open it, and drag LowTide into Applications. You need macOS 14 or later.
2. Open LowTide. macOS stops it the first time, because Apple hasn't checked it. Click **Done**.
3. In **System Settings > Privacy & Security**, scroll down and click **Open Anyway**.
4. Press **Scan this Mac** on the Overview. LowTide then explains how to turn on Full Disk Access. You can skip that, but then it can't see Mail, Messages, Photos, Safari, the Trash and data inside other apps.

Apple only checks apps from makers who pay for its developer program, and LowTide isn't in it yet. That's also why you have to allow it and turn on Full Disk Access again after each new version.

To look around with made-up data first, open the app from Terminal:

```bash
open -a LowTide --args -demo YES
```

### Build it yourself

You need Xcode 26 or later. Open `LowTide.xcodeproj` and press Run, or use Terminal:

```bash
xcodebuild -project LowTide.xcodeproj -scheme LowTide -configuration Release -derivedDataPath build
open build/Build/Products/Release/LowTide.app
```

## The website

Visit [lowtide-ey5.pages.dev](https://lowtide-ey5.pages.dev/), where the tide goes out as you scroll through a 3D sea. [How it's made](website/README.md)

<a href="https://lowtide-ey5.pages.dev/"><img alt="The top of the website. Big glass letters spell LowTide in a calm sea at sunset, next to a palm and a floating coconut." src="docs/images/website-sea.jpg"></a>

<p align="center">
  <img width="49%" alt="A little further down, the tide is out. The letters stand on wet sand, with a crab and shells in front of them." src="docs/images/website-beach.jpg">
  <img width="49%" alt="The storage map, made of pieces of sea glass on the sand. A list next to it shows what's inside one piece." src="docs/images/website-map.jpg">
  <img width="49%" alt="A window with the app in it, where you can switch between its seven screens." src="docs/images/website-app.jpg">
  <img width="49%" alt="The end of the page at night. The letters glow in the dark sea under the moon." src="docs/images/website-night.jpg">
</p>

## Tests

```bash
xcodebuild test -project LowTide.xcodeproj -scheme LowTide -destination 'platform=macOS'
```

The tests run on pretend Macs made of temporary files, so they never change your own.

## Project layout

| Folder | What's inside |
| --- | --- |
| `Engine` | Scanning, cleaning, records and live readings, without any interface code |
| `LowTide` | The interface: screens, design, the beach theme, and the store that connects them to the engine |
| `Tests` | Tests for the engine and for what happens behind the buttons |
| `Config` | The texts macOS shows when it asks for permission |
| `scripts` | The privacy check, and the script that makes the download |
| `website` | The website, a single page without a build step |

## Contributing

Ideas, bug reports and design feedback are welcome. A change to what LowTide may remove needs a test that shows it stays safe.

Turn on the privacy check before your first commit:

```bash
git config core.hooksPath .githooks
```

It stops a commit or push that contains your user name, home folder, personal email, passwords, keys or signing files. Please use made-up names and paths in sample data, screenshots and bug reports.

## License

LowTide is released under the [GNU General Public License v3.0](LICENSE).
