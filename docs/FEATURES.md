# Features

Everything LowTide does, and how each part is checked. The tests run on pretend Macs made of temporary files, so they never change anything on a real one.

Names in the last column are test suites in [`Tests`](../Tests).

## Overview

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 1 | Free space | Shows how full the disk is, and when it will be full at the current pace | `JournalTests` |
| 2 | Scan | Measures the whole disk in seconds. Shows progress and can be stopped | `DiskScannerTests`, `StoreTests` |
| 3 | Worth fixing first | Picks up to three things: what's wrong now, then what frees the most without risk | `AdviceTests` |
| 4 | What grew this month | The areas that got bigger, from LowTide's own daily record | `JournalTests` |
| 5 | Live readings | Memory, processor, battery and temperature | `MonitorTests` |
| 6 | Security check | Shows whether FileVault, Gatekeeper, the firewall and XProtect are on | `SecurityTests` |

## Storage

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 7 | Storage map | Every folder is a piece of sea glass. Click to dive in, or show only what's old or what comes back by itself | `MapTests` |
| 8 | What grew | A chart of used space with a forecast, and the areas that grew or shrank in a month, three months or a year | `JournalTests` |
| 9 | Large and old files | Files of 50 MB or more in your own folders, with the date they were last opened | `BigFilesTests` |

## Cleanup

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 10 | App caches | Files that apps make again. Caches of open apps are locked | `EverydayTests` |
| 11 | Old installers | Installers in Downloads and on the Desktop. Ticked only when the app is installed | `EverydayTests` |
| 12 | Leftovers | Data from apps that are gone. Only folders with an exact app ID, and only when nothing on the Mac uses it, not even another app from the same maker | `EverydayTests` |
| 13 | Logs and crash reports | Those older than a week | `EverydayTests` |
| 14 | iCloud files | Frees the copy on this Mac when iCloud has the whole file | `PlanTests` |
| 15 | Duplicates | Files with exactly the same contents. One copy always stays, and code projects are left out | `DuplicatesTests` |
| 16 | Similar photos | Shots from the same moment that look nearly the same. Keeps the sharpest, and you can choose another | `SimilarPhotosTests` |
| 17 | Mail attachments | Copies of attachments you opened. The originals stay in your messages | `EverydayTests` |
| 18 | Browser data | History and cookies. Never bookmarks or passwords | `EverydayTests` |
| 19 | Trash | What you threw away yourself, apart from LowTide's own cleanups | `EverydayTests` |

## Developer and AI

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 20 | Xcode build files | DerivedData for each project, and device support files | `DeveloperToolsTests` |
| 21 | Android and Gradle | Libraries, build caches, and old Gradle and Android Studio versions. Your settings and local history stay | `DeveloperToolsTests` |
| 22 | Package downloads | npm, Homebrew, pip, uv, CocoaPods, Yarn, pnpm, Bun, Go, Rust and more | `DeveloperToolsTests` |
| 23 | AI models | Ollama, LM Studio, Hugging Face, Whisper and GPT4All. Parts that models share stay until the last one goes | `DeveloperToolsTests` |
| 24 | Docker | Unused images and build cache. Volumes are shown but never removed | `DeveloperToolsTests` |
| 25 | Simulators | iOS versions Xcode downloaded, except the ones in use | `DeveloperToolsTests` |
| 26 | Old project folders | `node_modules` and similar folders in projects you haven't touched for 6 months | `DeveloperToolsTests` |
| 27 | AI coding tools | Old sessions and downloads from Claude Code, Codex and the Claude app | `DeveloperToolsTests` |

## Cleaning

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 28 | Review first | Shows everything that goes, then moves it to the Trash for 7 days | `CleanerTests`, `SafetyGuardTests`, `StoreTests` |
| 29 | Receipt | Shows the space that was promised, what was measured, and what was left alone and why | `CleanerTests`, `DeveloperToolsTests` |

## Apps

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 30 | Installed apps | Every app with its full size: the app, its data and its caches | `AppFilesTests` |
| 31 | Uninstall, clear or reset | Removes an app with or without its data, or clears only its caches or settings. All of it can be put back | `AppFilesTests`, `StoreTests` |
| 32 | Not used lately | Apps you haven't opened for 6 months | `StoreTests` |
| 33 | Updates | Finds new versions in the App Store, through Homebrew and at each app's own address | `UpdatesTests` |
| 34 | Startup items | Shows what starts by itself, and turns it off without deleting it | `StartupTests` |

## Performance

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 35 | Live monitors | Memory, processor, graphics, battery, temperature and network | `MonitorTests` |
| 36 | Memory history | Memory of each app over an hour, a day or a week, and a warning when an app keeps using more | `ClimbTests`, `JournalTests` |
| 37 | Heaviest apps | The apps that use the most memory and processor time, with a button to quit them | `MonitorTests` |

## History

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 38 | Put back or free now | Undoes a cleanup, or frees its space early. If an app made newer files since, those stay in the Trash. This also works after a restart or a crash | `CleanerTests`, `StoreTests` |
| 39 | Never touch | Folders you protect are left out of every list and every cleanup | `SafetyGuardTests`, `StoreTests` |

## Everywhere

| # | Feature | What it does | Checked by |
| --- | --- | --- | --- |
| 40 | Menu bar panel | Free space, live readings and the apps that use the most memory | `StoreTests` for its readings |
| 41 | Full Disk Access helper | Explains what LowTide can't see without it, and opens the right setting | `StoreTests` |
| 42 | Beach theme | Sand, a palm, shells and a small crab around the water. The more space is free, the more beach you see. Turn it off in Settings, in the View menu, or with a right-click on the beach | `BeachTests` |

## A completely full disk

People often look for a cleaning app when nothing fits any more, so LowTide is also tested on a tiny disk without a single free byte (`FullDiskTests`). Nothing can wait in the Trash then, so LowTide says so and frees the space right away.

## Not tried yet

These parts are built, but nobody has tried them on a real Mac:

- Removing an App Store app, where Finder asks for your password
- Freeing the local copy of a file that's really in iCloud
- Removing Docker images and simulators. The tests use recorded answers from both tools
- Searching a large library in the Photos app
- Intel Macs, and macOS 14, 15 and 26. LowTide is built for them, but nobody has run it there yet

If you try one of these, please say how it went in an issue.

## Left out on purpose

- **A button to free up memory.** macOS manages memory well by itself, and emptying it by force makes apps slower. LowTide shows which app uses too much instead.
- **Virus scanning.** macOS has XProtect for that. LowTide only checks that it's there.
- **Cleaning Google Drive, OneDrive, Dropbox or Gmail.** Deleting a synced file deletes it everywhere.
