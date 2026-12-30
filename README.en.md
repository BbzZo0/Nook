<h1 align="center">Nook · Dynamic Island for macOS</h1>
<p align="center">Control music, move files across displays and check off tasks at the top of your Mac. No notch required.</p>

<p align="center">
  <strong><a href="https://github.com/BbzZo0/Nook/releases/download/v1.17.6/Nook-1.17.6-arm64-adhoc.dmg">↓ Download for macOS (DMG · v1.17.6)</a></strong>　·　<a href="https://bbzzo0.github.io/Nook/en/">Interactive demo</a>　·　<a href="https://github.com/BbzZo0/Nook/releases/tag/v1.17.6">Release notes</a>　·　<a href="README.md">简体中文</a>
</p>
<p align="center"><sub>Apple silicon · macOS 14 or later · Simplified Chinese app interface</sub></p>

The preview uses an ad hoc signature and has no Apple notarization. macOS may block it. [Verify the DMG](https://github.com/BbzZo0/Nook/releases/download/v1.17.6/Nook-1.17.6-arm64-adhoc.dmg.sha256) · [Build locally](Docs/BUILD.md)

<p align="center">
  <a href="https://bbzzo0.github.io/Nook/en/#demo"><img src="Docs/Nook-demo.gif" width="100%" alt="Nook expands to show the player, tasks and file shelf, then folds back into the menu bar"></a>
</p>

## Your first file handoff

1. Save the DMG and checksum to the same folder and [verify the download](Docs/BUILD.md). Save temporary shelf items before quitting an older copy.
2. Open the DMG, drag Nook into Applications and launch it. Hover at the top center of a display. Choose **… → 固定展开** to keep the panel open. Click the pin to restore automatic collapse.
3. Drag a file from Finder to the top edge. Switch desktops or displays, then drag the file into another app. The original stays where it was.

Nook hides in native full screen and Mission Control. Choose **… → 设置** for music, lyrics, shelf and sync settings. Use the capsule in the menu bar to quit. [User guide in Chinese](Docs/Guide.zh-CN.md)

## Things to try

| Task | Where to start |
| --- | --- |
| Change tracks | Drag the progress bar or check headphone battery in the expanded player. The compact view shows artwork and audio levels. |
| Move files between displays | Drop files onto the shelf. Press Space to preview or right-click for AirDrop, archives, PDF merging and image conversion. |
| Copy text from a screenshot | Copy an image and open the screenshot tab (截图). Right-click to recognize text or pin the image. Text and links go to clipboard history (剪贴板). |
| Plan the day | Sync tasks to Today in Reminders. Start a focus timer beside a task. Click the date to manage calendar events or open a meeting link. |
| Follow a Codex task | Crossed orbits indicate work in progress, a bracketed exclamation mark requests approval, a pixel speech bubble requests a reply, and a sunrise marks an unread result. Click the Codex icon and choose a recent thread to open it in the local Codex desktop app. |
| Check the camera | Choose **… → 镜子** for a round front-camera preview. Scroll or pinch to zoom. Collapsing the panel stops the camera. |

<details>
<summary>See sample screens</summary>

| Calendar | Screenshots | Focus |
| --- | --- | --- |
| ![Today](Docs/agenda-refresh.png) | ![Screenshots](Docs/screenshots.png) | ![Focus timer](Docs/focus-timer.png) |

Examples use fictional data. Some screenshots show earlier versions.
</details>

## Before you start

- **Clipboard history is on by default.** Nook keeps newly copied text and images in memory. Pause recording before copying sensitive data. Quitting clears the history and shelf references. Read [Privacy and permissions](PRIVACY.md) for details.
- **Sync changes system data.** With Reminders sync enabled, deleting a linked task also deletes the system reminder. Deleting an event changes the selected calendar.
- **Compatibility varies.** Audio levels require macOS 14.2 or later and system audio permission. Playback and some battery readings depend on private APIs. System, player or Codex updates can affect these integrations.

## Performance and local builds

Nook uses Swift and AppKit. On one Mac, the app and music helper together used a median 23.05 MiB of physical memory during a 30-second test with the panel collapsed. Workloads and hardware vary. [Measurements and limitations in Chinese](Docs/Nook-1.13.6-Performance.md)

Run these commands from the repository with Swift 6 and the macOS 26 SDK. No developer account is required.

```sh
./Scripts/build.sh --adhoc
./Scripts/verify-app.sh
open ./build/Nook.app
```

## Development and credits

[Build and test](Docs/BUILD.md) · [Contribute](CONTRIBUTING.md) · [Performance measurements in Chinese](Docs/Nook-1.13.6-Performance.md) · [Security](SECURITY.md)

Nook's own code uses the [MIT license](LICENSE). Window and shelf logic draws on [poshak2004/island](https://github.com/poshak2004/island). Music support uses [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter). See [third-party notices](THIRD_PARTY_NOTICES.md) for versions and licenses.
