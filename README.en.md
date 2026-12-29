<p align="center">
  <a href="Docs/Nook-demo.gif"><img src="Docs/Nook.png" width="100%" alt="Nook for macOS with music controls and today's tasks in a glass panel"></a>
</p>

<p align="center">
  <a href="README.md">简体中文</a> · English · <a href="Docs/Nook-demo.gif">Watch the demo</a> · <a href="Docs/Guide.zh-CN.md">User guide in Chinese</a> · <a href="CHANGELOG.md">Changelog</a>
</p>

# Nook for macOS

Drag a file to the top edge of your Mac, switch desktops, then drag it from Nook into another app. The same panel holds playback controls, tasks and your next meeting.

Hover at the top center of a display to expand the panel. Move away to collapse it or click the pin to keep it open. Each display has its own panel and shares the same file shelf. Nook hides in native full screen and Mission Control.

**Requirements**　Apple silicon · macOS 14 or later · Any display, with or without a notch · Simplified Chinese interface

## Get started

Download and extract the source. In the project directory, run the following commands with Swift 6 and the macOS 26 SDK from Xcode or the matching Command Line Tools.

```sh
./Scripts/build.sh --adhoc
open ./build/Nook.app
```

This build does not require a developer account or create a Keychain certificate. Look for the capsule in the menu bar to change settings, hide Nook or quit.

A DMG marked `adhoc` is an unnotarized preview. Verify its checksum before use. macOS may block it. For everyday use, the [build guide](Docs/BUILD.md) explains how to keep a consistent signing identity. Quit other copies first to avoid simultaneous writes to shared tasks.

## Things to try

| Task | Where to start |
| --- | --- |
| Change tracks | Drag the progress bar below the player. The compact view can show audio levels and headphone battery status. |
| Move files between displays | Drop files onto the shelf. Press Space to preview or right-click for AirDrop, archives, PDF merging and image conversion. |
| Copy text from a screenshot | Copy an image and open the screenshot tab (截图). Right-click to recognize text or pin the image. Text and links go to clipboard history (剪贴板). |
| Plan the day | Sync tasks to Today in Reminders. Start a focus timer beside a task. Click the date to manage calendar events or open a meeting link. |
| Follow a Codex task | The compact indicator tracks work and unread replies. Click the Codex icon and choose a recent thread to open it in the local Codex desktop app. |
| Check the camera | Click the mirror for a round front-camera preview. Scroll or pinch to zoom. Collapsing the panel stops the camera. |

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

## Development and credits

[Build and test](Docs/BUILD.md) · [Contribute](CONTRIBUTING.md) · [Performance measurements in Chinese](Docs/Nook-1.13.6-Performance.md) · [Security](SECURITY.md)

Nook's own code uses the [MIT license](LICENSE). Window and shelf logic draws on [poshak2004/island](https://github.com/poshak2004/island). Music support uses [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter). See [third-party notices](THIRD_PARTY_NOTICES.md) for versions and licenses.
