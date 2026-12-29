# 参与开发 · Contributing

中文和英文反馈都欢迎。提交问题时，请说明 macOS 版本、芯片、Nook 版本、复现步骤，以及期望和实际结果。界面问题请补充屏幕缩放比例、刘海和外接屏情况。使用测试数据复现，遮住姓名、文件位置、日程、通知、会话标题和设备标识。请勿把私人数据库或签名材料放进仓库。

Reports and pull requests are welcome in Chinese or English. Reproduce issues with sample data. Include the macOS and Nook versions, chip, steps, expected result and actual result. For window placement, include the display layout, scaling and notch. Keep sensitive information out of public issues and logs.

## Development

Use an Apple silicon Mac with a logged-in graphical session, Swift 6 and the macOS 26 SDK. The deployment target is macOS 14. Run these commands at the repository root.

```sh
./Scripts/build.sh --adhoc
./Scripts/verify-app.sh
./Scripts/test.sh
```

The ad hoc build goes in `build/Nook.app`. Quit other copies before launching. To reuse a stable signing identity on your Mac, follow the [build guide](Docs/BUILD.md).

- Keep UI and event handling in `Sources/`. Add regression cases in `Tests/` and invoke new test functions from `Tests/Tests.swift`.
- Keep tests offline with disposable folders, named pasteboards, simulated services and sample databases. Never add personal files to fixtures.
- For animation and resource changes, run `./Scripts/test.sh --stress --long`. For CPU timings, follow the [benchmark instructions](Docs/Nook-1.12.3-Performance.md). Identify the hardware and workload when sharing measurements.
- Keep interface text concise. Check keyboard access, Reduce Motion and both notched and external display layouts when applicable.
- The documentation banner uses synthetic data and offscreen AppKit controls. Run `./Scripts/showcase.sh` with FFmpeg available to regenerate its PNG and GIF. Building Nook itself does not require FFmpeg.
- Update the [changelog](CHANGELOG.md) for user-visible changes and preserve all upstream notices. Contributions to Nook are under its [MIT license](LICENSE). Include the source, version and license of any third-party material.
