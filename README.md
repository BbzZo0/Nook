<h1 align="center">Nook · Mac 灵动岛</h1>
<p align="center">把音乐、暂存文件和今日待办收进屏幕顶边。没有刘海的显示器也能用。</p>

<p align="center">
  <strong><a href="https://github.com/BbzZo0/Nook/releases/download/v1.20.0/Nook-1.20.0-arm64-adhoc.dmg">↓ 下载 macOS 预览版 (DMG · v1.20.0)</a></strong>　·　<a href="https://bbzzo0.github.io/Nook/">官网与交互演示</a>　·　<a href="https://github.com/BbzZo0/Nook/releases/tag/v1.20.0">版本说明</a>　·　<a href="README.en.md">English</a>
</p>
<p align="center"><sub>Apple 芯片 · macOS 14 或更高版本 · 简体中文界面</sub></p>

预览版采用临时签名，未经 Apple 公证，macOS 可能阻止打开。[SHA-256 校验文件](https://github.com/BbzZo0/Nook/releases/download/v1.20.0/Nook-1.20.0-arm64-adhoc.dmg.sha256) · [本机构建](Docs/BUILD.md)

<p align="center">
  <a href="https://bbzzo0.github.io/Nook/#demo"><img src="Docs/Nook-demo.gif" width="100%" alt="Nook 展开，显示播放进度、今日待办和文件暂存，随后收回屏幕顶部"></a>
</p>

## 第一次使用

1. 将 DMG 和校验文件放到同一目录，按[安装指南](Docs/BUILD.md)核对 SHA-256。升级前先保存需要的暂存内容并退出旧版。
2. 打开 DMG，把 Nook 拖进「应用程序」并启动。将鼠标移到屏幕顶部中央。选择「… → 固定展开」可保持面板打开，点击图钉可恢复自动收起。
3. 从访达拖一个文件到屏幕顶边。换个桌面或显示器，再把它拖进目标应用。原文件保留在原处。

进入原生全屏或调度中心时，面板会隐藏。点「… → 设置」可调整音乐、歌词、暂存和同步选项。点菜单栏的胶囊图标可退出。[完整使用手册](Docs/Guide.zh-CN.md)

## 试一试

| 想做的事 | 在哪里操作 |
| --- | --- |
| 切歌、调整进度 | 展开播放器，拖动封面下方的进度条或查看耳机电量。收起后可显示小封面和实时音柱。 |
| 暂存文件 | 拖到屏幕顶边。按空格预览，右键可隔空投送、解压、压缩、合并 PDF 或转换图片。 |
| 从截图里提取文字 | 用常用工具复制图片，打开「托盘 → 截图」。右键可识别文字或贴屏。文字和链接另存于「剪贴板」。 |
| 安排今天 | 添加待办并同步到提醒事项「今天」，从待办旁启动专注计时。点日期可查看、新建或删除日程，打开会议链接。 |
| 查看 Codex 进度 | 收起时，交叉轨道表示工作中，方括号内的感叹号表示等待确认，像素消息框表示等待回复，日出表示完成未读。展开后点 Codex 图标，选择会话跳转。此功能需要本机 Codex 桌面客户端。 |
| 会前整理 | 选择「… → 镜子」打开圆形前置相机预览。滚动或捏合可放大，收起面板即停止预览。 |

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

## 性能与构建

Nook 使用 Swift 和 AppKit。1.13.6 在一台 Mac 上收起运行 30 秒，主程序和音乐助手合计物理内存中位数为 23.05 MiB。使用截图、播放音乐或连接不同设备时会有变化。[测试方法和已知限制](Docs/Nook-1.13.6-Performance.md)

在项目目录使用 Swift 6 和 macOS 26 SDK 构建，无需开发者账号。

```sh
./Scripts/build.sh --adhoc
./Scripts/verify-app.sh
open ./build/Nook.app
```

## 开发与许可

[构建与测试](Docs/BUILD.md) · [贡献指南](CONTRIBUTING.md) · [性能实测](Docs/Nook-1.13.6-Performance.md) · [安全反馈](SECURITY.md)

Nook 自有代码采用 [MIT 许可证](LICENSE)。窗口与文件暂存等逻辑改编自 [poshak2004/island](https://github.com/poshak2004/island)，音乐信息与控制使用 [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter)。各自的许可和版本见[第三方声明](THIRD_PARTY_NOTICES.md)。
