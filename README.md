<p align="center">
  <a href="Docs/Nook-demo.gif"><img src="Docs/Nook.png" width="100%" alt="Nook for macOS，展开的黑玻璃面板中显示播放器和今日待办"></a>
</p>

<p align="center">
  简体中文 · <a href="README.en.md">English</a> · <a href="Docs/Nook-demo.gif">查看动图</a> · <a href="Docs/Guide.zh-CN.md">使用手册</a> · <a href="CHANGELOG.md">更新日志</a>
</p>

# Nook 灵动岛

把文件拖到 Mac 屏幕顶边，切到另一个桌面，展开 Nook，再把文件拖进目标应用。你也可以在这里切歌、勾掉待办，或查看下一场会议。

鼠标停在屏幕顶边中央时，面板会自动展开。移开后收回，点图钉可保持展开。每块显示器有独立的面板，暂存内容共享。进入原生全屏或调度中心时，面板会自动隐藏。

**运行环境**　Apple 芯片 Mac · macOS 14 或更高版本 · 有无刘海均可 · 简体中文界面

## 开始使用

下载源码并解压，在项目目录打开终端。构建需要 Swift 6 和 macOS 26 SDK，可通过 Xcode 或对应的 Command Line Tools 安装。

```sh
./Scripts/build.sh --adhoc
open ./build/Nook.app
```

这条构建命令不需要开发者账号，也不会创建钥匙串证书。首次运行时，在菜单栏找到胶囊图标。常用开关、隐藏和退出都在这里。

如果拿到的是带 `adhoc` 标记的 DMG，请先核对校验值。它是未公证的预览包，macOS 可能阻止打开。长期使用建议按[安装与构建指南](Docs/BUILD.md)配置本机签名。请先退出其他副本，避免同时修改同一份待办。

## 试一试

| 想做的事 | 在哪里操作 |
| --- | --- |
| 切歌、调整进度 | 展开播放器，拖动封面下方的进度条。收起后可显示实时音柱和耳机电量。 |
| 暂存文件 | 拖到屏幕顶边。按空格预览，右键可隔空投送、解压、压缩、合并 PDF 或转换图片。 |
| 从截图里提取文字 | 用常用工具复制图片，打开「托盘 → 截图」。右键可识别文字或贴屏。文字和链接另存于「剪贴板」。 |
| 安排今天 | 添加待办并同步到提醒事项「今天」，从待办旁启动专注计时。点日期可查看、新建或删除日程，打开会议链接。 |
| 查看 Codex 进度 | 收起时看状态环和完成对勾。展开后点 Codex 图标，选择会话跳转。此功能需要本机 Codex 桌面客户端。 |
| 会前整理 | 点镜子图标打开圆形前置相机预览。滚动或捏合可放大，收起面板即停止预览。 |

<details>
<summary>查看日程、截图和专注计时示例</summary>

| 今日日程 | 截图暂存 | 专注计时 |
| --- | --- | --- |
| ![日程](Docs/agenda-refresh.png) | ![截图](Docs/screenshots.png) | ![番茄钟](Docs/focus-timer.png) |

示例图使用虚构数据，部分功能截图来自较早版本。
</details>

## 使用前请留意

- **剪贴板历史默认开启。** Nook 在内存中保存启动后复制的文字和图片。复制敏感内容前可点暂停。退出后历史与暂存列表清空，原文件仍在。详情见[隐私与权限](PRIVACY.md)。
- **同步会修改系统数据。** 启用提醒事项同步后，在 Nook 删除关联待办也会删除对应的系统提醒。删除日程会修改所选日历。
- **兼容性取决于系统和设备。** 实时音柱需要 macOS 14.2 或更高版本和系统音频权限。媒体控制与部分设备电量读取依赖非公开接口。系统、播放器或 Codex 更新可能改变这些功能的可用性。

## 开发与许可

[构建与测试](Docs/BUILD.md) · [贡献指南](CONTRIBUTING.md) · [性能实测](Docs/Nook-1.13.6-Performance.md) · [安全反馈](SECURITY.md)

Nook 自有代码采用 [MIT 许可证](LICENSE)。窗口与文件暂存等逻辑改编自 [poshak2004/island](https://github.com/poshak2004/island)，音乐信息与控制使用 [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter)。各自的许可和版本见[第三方声明](THIRD_PARTY_NOTICES.md)。
