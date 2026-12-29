# Third-party notices

Nook's own code is available under the [MIT License](LICENSE). The following upstream licenses and authorship notices still apply to their respective components.

| Upstream | Revision | Use in Nook | License |
| --- | --- | --- | --- |
| [poshak2004/island](https://github.com/poshak2004/island/tree/7c2a2ef4f042273cae3eb24b65d599fa00bb3a28) | `7c2a2ef` | Adapted window geometry, panel behavior, media-key fallback and file shelf logic in Sources | [MIT, © 2026 poshak2004](Resources/Island-LICENSE.txt) |
| [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter/tree/9e9dcbe4f05e322a35e818c256b3e960c3a74f28) | `9e9dcbe` | Media state, artwork and playback support in [Vendor/MediaRemoteAdapter](Vendor/MediaRemoteAdapter) | [BSD 3-Clause, © 2025 Jonas van den Berg and contributors](Vendor/MediaRemoteAdapter/LICENSE) |

The vendored adapter includes local changes to process termination monitoring and ownership of media command lists. Keep the copyright notices in the source files, including notices for individual contributors. Attribution does not imply endorsement.

The build copies all three license texts to `Nook.app/Contents/Resources` as `Nook-LICENSE.txt`, `Island-LICENSE.txt` and `MediaRemoteAdapter-LICENSE.txt`. Keep them with redistributed builds. The system frameworks and fonts used at runtime are supplied by macOS.
