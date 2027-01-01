# 安装与构建 · Install and build

[中文主页](../README.md) · [English](../README.en.md) · [Permissions](../PRIVACY.md)

## 从源码试用

运行目标为 macOS 14 及以上，当前验证平台为 Apple 芯片。构建需要 Swift 6 和 macOS 26 SDK。系统 SDK 的版本可以高于应用的运行目标。项目已附带所需第三方源码，无需下载 Swift 软件包。

解压源码后，在可见图形桌面的终端进入项目根目录。先退出其他副本，以免同时读写同一个待办文件。退出前请保存暂存区里仍需使用的内容。

```sh
xcrun swiftc --version
xcrun --show-sdk-version
./Scripts/build.sh --adhoc
./Scripts/verify-app.sh
open ./build/Nook.app
```

如果没有 `xcrun`，先安装 Xcode Command Line Tools。重新构建临时签名版后，系统可能再次要求权限。界面为简体中文，应用从菜单栏的胶囊图标退出。

同一份源码只保留一个日常使用的应用。根目录已有 `Nook.app` 时，直接运行 `./Scripts/build.sh` 更新它。若要从试用版切换到本机签名版，请先退出试用版，将 `build/Nook.app` 移到废纸篓。只制作安装包时直接运行 `./Scripts/package.sh`，无需移走现有应用。

## 本机长期使用

希望在多次编译之间保持签名身份时，在新 Mac 上首次执行 `./Scripts/setup-signing.sh`。脚本在登录钥匙串中创建本机代码签名证书和不可导出的私钥，不添加系统信任。后续只需运行构建命令。请妥善保管已有签名身份。

```sh
./Scripts/setup-signing.sh
./Scripts/build.sh
open ./Nook.app
```

普通构建写入项目根目录。已有应用的签名身份或标识不匹配时，脚本会停止替换。公开版标识为 `local.nook.desktop`。升级已有私人构建时，根目录的 `.nook-bundle-id` 可保留旧标识。此文件仅供默认本机构建使用，不随源码分发。设置和系统权限可能按标识与签名区分。两种构建共用 `~/Library/Application Support/Nook/todos.json`。

## 发布签名更新包

维护者在发布机上运行 `xcrun swift Scripts/SignUpdate.swift --init`，首次生成 Ed25519 密钥，之后只输出已有公钥。私钥保存在 `~/.config/nook-release/ed25519.key`，请在仓库外安全备份，切勿上传。发布用公钥必须与已安装客户端的 `NookUpdatePublicKey` 一致。分支项目需要改用自己的公钥、应用标识和发布仓库地址。

提高版本号和构建号后，运行 `./Scripts/package.sh --with-update`。脚本从同一份公开构建生成 DMG、SHA-256 校验文件、更新 ZIP 和签名。只需要更新包时可单独运行 `./Scripts/package-update.sh`。两种方式都会从源码构建、校验应用和公钥，并在退出时清理临时目录，保留 `dist/` 中的成品。打包过程不会读取或覆盖已有的本机版和试用版。

将成品添加到对应 GitHub Release，标签格式为 `v主版本.次版本.修订号`。脚本不会上传。客户端从公开发布订阅读取数字版本标签，包含使用该格式的预览版。签名校验独立于 Apple 的代码签名和公证流程。

## DMG 预览版

将磁盘映像和对应的 `.sha256` 文件放入同一文件夹。在该目录中核对 SHA-256，示例使用本版文件名。

```sh
shasum -a 256 -c Nook-1.20.0-arm64-adhoc.dmg.sha256
```

校验值用于核对文件内容。请从可信来源取得校验值。双击打开映像，将 Nook 拖到「应用程序」后推出磁盘。带 `adhoc` 的应用使用临时签名，未使用 Developer ID 签名或经 Apple 公证，macOS 可能阻止运行。遇到系统阻止时建议审阅源码并在本机编译。参见 [Apple 的应用安全说明](https://support.apple.com/en-us/102445)。

## English

**Requirements.** The app targets macOS 14 or later on Apple silicon. Use Swift 6 and the macOS 26 SDK from Xcode or its Command Line Tools. Dependencies are vendored. Use the first command block above at the repository root for a quick, ad hoc build in `build/Nook.app`. Quit other copies first. Save any temporary items you need before quitting.

**Stable local identity.** The second command block creates a local certificate and non-exportable key in your login Keychain. Run the setup script once and reuse `./Scripts/build.sh` for later builds. This path writes `Nook.app` at the repository root. The optional ignored file `.nook-bundle-id` preserves an older bundle ID for local builds. Ad hoc builds always use the public ID in the plist. Preferences and permissions may differ between builds. All builds share the same local task file.

**Disk image.** Verify the DMG against a checksum obtained from a trusted source using the command above. Open the disk image, drag Nook to Applications and eject the volume. The preview is ad hoc signed and has no Apple notarization. Gatekeeper may block it. Review the source and build locally if necessary. See [Apple's app safety guidance](https://support.apple.com/en-us/102445).

## 测试与打包 · Testing and packaging

Run the tests in a logged-in macOS graphical session. They use sample data, independent pasteboards and mock services. The long test exercises 2,000 cycles. Add `--leaks` to the long test to keep its process alive for 20 seconds for a separate `leaks PID` check.

```sh
./Scripts/test.sh
./Scripts/test.sh --stress --long
./Scripts/package.sh
```

Keep one standalone build per checkout. If `Nook.app` already exists at the root, update it with `./Scripts/build.sh`. To switch from a preview to a locally signed build, quit the preview and move `build/Nook.app` to the Trash first.

Packaging builds a fresh public app in a temporary directory, verifies it and cleans up on exit. It leaves existing local and preview apps untouched. The default command writes a DMG and SHA-256 checksum under `dist/`. Maintainers with the release signing key can add `--with-update` to produce a signed update ZIP from the same build or run `./Scripts/package-update.sh` for the ZIP and signature alone. No files are uploaded. For public Developer ID distribution, see [Apple's notarization documentation](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
