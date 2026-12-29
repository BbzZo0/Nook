# Changelog · 更新日志

## 1.13.6 · Build 38

### 切页与资源使用

- 待办、暂存文件、截图和剪贴板四个列表复用 AppKit 控件。切走时清空历史预览，重置行操作和选择状态。
- 调整主标签动画的减速曲线，保留 180 毫秒时长和「减弱动态效果」支持。
- 为行高变化、空列表、滚动后的多选状态和删除操作增加回归测试。详见[切页实测](Docs/Nook-1.13.6-Performance.md)。

### Open-source packaging

- Includes the MIT license for the project's own code and preserves both upstream licenses in source and app bundles.
- Adds a separate ad hoc build, a disk image script, bilingual documentation and macOS checks.
- The interface is in Simplified Chinese. See [build notes](Docs/BUILD.md) for platform requirements and distribution limits.

### Known limitations

Media control and parts of the battery reader rely on private macOS interfaces. Codex integration depends on the format of local desktop data. Neither behavior is guaranteed across system or client upgrades. In local testing, the system Perl helper reported a 1,536-byte allocation that was also observed with idle Perl. The [test notes](Docs/Nook-1.13.6-Performance.md) distinguish this from measurements of the main application.
