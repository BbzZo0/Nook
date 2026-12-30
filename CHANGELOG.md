# Changelog · 更新日志

## 1.16.5 · Build 48 · 公开预览版

- 移除系统音量、静音和屏幕亮度监听及对应的动画和菜单项。调整时只显示 macOS 原生提示，音乐实时音柱和耳机电量保留。

## 1.16.4 · Build 47 · 公开预览版

- 修复点击待办输入框后移出鼠标，面板偶尔保持展开的问题。收起时保留待办草稿，输入法组字和拖放期间会暂缓收起。
- 精简「…」菜单。音乐、歌词、暂存和同步选项集中到岛内设置页，开关、单选和操作按钮各有不同的外观。

## 1.16.3 · Build 46 · 本地试用

- 展开面板右侧的计时器和「…」合为一个玻璃胶囊。镜子和固定展开移入「…」。固定后，计时器旁会显示图钉，点击即可取消固定。

## 1.16.2 · Build 45 · 公开预览版

- 修复带刘海的 Mac 展开时顶部出现黑色横条的问题。封面主色延伸到屏幕上沿，收起后仍保持纯黑。

## 1.16.1 · Build 44 · 本地试用

- 全局搜索新增「工作组」分类。「全部」也能按组名、组内文件名或两者的组合查找，点击或回车可将整组放入暂存。
- 每组只显示一条结果，优先显示组名匹配。复用现有路径记录，仅在放入暂存时检查文件是否可用。

## 1.16.0 · Build 43 · 本地试用

- 新增全局搜索。按 ⇧⌘空格或打开「… → 全局搜索」，跨暂存文件名、待办、剪贴板和截图文字查找。
- 支持多词搜索、分类筛选、键盘选择、定位条目和复制完整原文。
- 只在搜索期间使用本机 Vision 逐张识别图片。关闭搜索时取消任务、清除临时文字，不建立常驻索引。

## 1.15.1 · Build 42 · 本地试用

- 右键展开面板的封面或耳机电量，可查看和切换 macOS 默认声音输出。蓝牙设备页也提供入口。打开菜单才读取输出列表，切换时再次核对设备。
- 点击展开后的封面返回当前播放器。收起时仍由整个面板响应点击。
- 拖动播放进度时同步预览目标位置的原文和译文，按住 Option 精调。松开后只发送一次跳转请求。

## 1.15.0 · Build 41 · 本地试用

- 网易云音乐、QQ 音乐和酷狗音乐分别向对应服务取词。Apple Music 可读取本机带时间标签的歌词。Apple Music 补充来源、Spotify、浏览器可分别授权使用 LRCLIB。
- 支持双语分行显示。点歌词可按 0.2 秒微调显示时间，按歌曲保留最近 64 条校准。
- 切歌或收起全部面板时取消待处理的歌词请求，暂停和隐藏时停止换行计时。

## 1.14.1 · Build 40 · 本地试用

- 歌名旁增加歌词开关，在音乐信息和进度条之间展示同步歌词。
- 可选网易云自动歌词，优先使用本地 LRC。切歌时取消旧请求，匹配或网络失败时可点按重试。

## 1.14.0 · Build 39 · 本地试用

- 文件工作组支持保存所选路径、合并恢复和管理，缺失文件可跳过。
- 展开时显示本地 LRC 同步歌词，支持暂停、切歌和调整进度。
- 新增系统音量、静音和受支持屏幕的亮度动画。
- 新增 GitHub 版本检查、签名更新包、可选空闲安装和启动失败回滚。
- 支持双指横滑切页、悬停查看长歌名和拖入时直接隔空投送。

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
