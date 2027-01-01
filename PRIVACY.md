# 隐私与权限 · Privacy and permissions

Nook 没有账户、分析服务或自己的云端。下表说明哪些信息会留在 Mac 上，哪些操作会交给系统或其他应用。具体权限提示取决于 macOS 版本和已有授权。

Nook has no account service, analytics SDK or cloud backend. Data stays on the Mac unless an operation involves a system service, a synced account, another app or a destination you choose. System prompts vary by macOS version and prior permissions.

## 默认行为与控制方式

| 功能 | 读取和保存的内容 | 如何控制 |
| --- | --- | --- |
| 悬停退出 | 仅在指针悬停于可见的灵动岛时向系统注册 ⌘Q。无需输入监控或辅助功能权限，不记录按键或鼠标轨迹。 | 移出灵动岛或隐藏面板即释放快捷键。 |
| 菜单栏避让 | 通过 macOS 的应用内和全局鼠标事件判断指针靠近刘海的方向和停留时间。仅在本机内存中临时保留用于判断的参考位置和计时信息，不记录完整轨迹，不读取点击内容，不写入磁盘或上传。 | 在「设置 → 外观与动画」关闭菜单栏避让，或隐藏灵动岛，都会移除这组监听。 |
| 剪贴板和截图 | 默认开启。记录启动或恢复后新复制的文字、链接和图片。文字和图片各限 20 条，内存预算分别为 2 MiB 和 10 MiB。跳过部分标记为保密、临时或自动生成的数据，无法识别所有敏感信息。 | 在「托盘 → 截图」或「剪贴板」中暂停，两者共用开关。垃圾桶只清空当前页。退出可清空两页。 |
| 文件与下载 | 暂存仅保留文件位置。下载提醒默认监听系统「下载」目录顶层的新变化，检查文件名、大小、时间和来源标记。反向文件暂存经用户开启后记录所选目录路径，处理新增项目的文件系统事件，在内存中保留最多 12 条自动引用。 | 在菜单栏关闭「下载完成提醒」，在「设置 → 暂存」单独关闭反向文件暂存。移除暂存项保留原文件，重命名会修改原件。 |
| 系统异常提醒 | 默认在普通桌面接收内存压力事件，定期读取整机 CPU 计数、主目录所在卷容量、可查询的普通应用主进程名称、标识与物理内存用量。近期样本仅在本机内存中处理，不记录窗口内容或上传。 | 在「设置 → 通知与动画 → 优先级」将「系统异常」设为静默，停止检测并释放样本。 |
| 全局搜索 | 只检索 Nook 暂存文件名、工作组名称和组内文件名、待办标题、剪贴板文字和链接及截图中的文字。工作组搜索仅匹配已保存的名称，不读取文件内容。「全部」和「截图」有查询词时，按需用本机 Vision 逐张识别。不上传或持久化搜索词、结果或识别文字。 | 关闭搜索释放临时结果。选择剪贴板结果会把原文写回系统剪贴板。菜单栏可关闭 ⇧⌘空格。系统只向 Nook 发送已注册的快捷键事件。 |
| 待办与日历 | 待办和关联标识写入 `~/Library/Application Support/Nook/todos.json`。提醒事项同步默认开启，需要系统授权。日历可读取当日事件及其中的会议链接。 | 在「…」分别关闭同步或停止读取日历。删除关联待办会同步删除系统提醒，确认删除日程会修改系统日历。账户服务可能同步到其他设备或通知参与者。 |
| Codex | 状态提醒默认开启。从本机 Codex 数据库只读查询任务状态和未读标记，打开会话页时查询标题与时间。偏好设置保存待查看的会话和任务标识，键名包含配置目录路径。 | 在菜单栏关闭「Codex 状态与完成提醒」可停用后台监听。手动打开会话页仍会查询本地索引。点击会话由系统打开 Codex。 |
| 音乐收藏 | 仅在你主动操作时，通过辅助功能访问网易云音乐「控制」菜单的喜欢状态，或通过自动化核对 Apple Music 当前曲目并读写喜爱状态。播放器可能按其账号设置同步。本机收藏只把歌名、歌手或播放器提供的副标题和来源应用标识写入 `~/Library/Application Support/Nook/favorites.json`。 | 右键封面可单独移除本机收藏。可在系统设置撤销辅助功能或自动化权限。 |
| 智能拖放 | 文件在本机处理，生成的副本保存在「下载/Nook」。网页快捷方式和二维码包含拖入的完整网址与参数，生成时无需向目标网站请求内容。 | 仅松手到对应区域并选择操作时执行。移除暂存记录不会删除输出文件。 |
| 播放器与耳机 | 读取系统播放信息、封面和设备报告的电量。用户点击封面时可切回已运行的播放器。仅在打开声音输出菜单时列出可用输出，选择设备后更改 Mac 默认声音输出。设备清单与标识不落盘。实时音柱在本机处理播放器输出，不保存音频。选择或使用备用媒体键时若权限不足，会打开辅助功能设置。仅在本机检查授权状态，不记录按键。 | 在「… → 设置 → 音乐」切回自动播放控制或关闭音柱。菜单栏可分别关闭耳机连接提醒和常驻电量。 |
| 工作组与歌词 | 主动保存后，工作组名和绝对路径写入 `~/Library/Application Support/Nook/groups.json`，LRC 副本写入同一目录的 `Lyrics/`。本地导入不联网。歌词时间校准在偏好中保存最多 64 组曲名与歌手的组合散列及偏移量。 | 在文件夹菜单删除工作组，或在「… → 实时歌词」移除当前副本。 |
| 网易云自动歌词 | 默认关闭。开启后按当前歌名在网易云桌面客户端的本地曲目和播放记录表中只读查找编号，用歌手和时长核对。无本地歌词时向 `music.163.com` 请求文字歌词。请求含编号及常规网络信息，不附加账号、Cookie、文件路径或歌名。歌词只在内存中保留。 | 歌名旁的气泡可隐藏并暂停请求。在「… → 实时歌词 → 歌词来源」单独关闭网易云。 |
| QQ 音乐、酷狗音乐 | 各自默认关闭。展开且缺少本地 LRC 时，QQ 音乐向 `c.y.qq.com` 和 `u.y.qq.com`、酷狗音乐向 `lyrics.kugou.com` 发送当前曲名和歌手进行搜索，并用对应服务返回的标识请求文字歌词。时长只在本机核对。 | 在「歌词来源」分别开关。 |
| Apple Music 歌词 | 默认关闭。经系统自动化授权后，在缺少已导入 LRC 时读取本机“音乐”中当前曲目的曲名、歌手、时长和歌词。 | 在「歌词来源」关闭，也可撤销系统自动化授权。 |
| LRCLIB | Apple Music 本机缺词补充、Spotify、浏览器各自默认关闭。启用后，仅在展开且缺少本地同步歌词时将对应播放器的曲名和歌手发送至 `lrclib.net`，用匹配编号取词。浏览器媒体标题和作者可能来自视频或隐私窗口。 | 每个来源单独授权。所有在线取词请求均包含常规网络信息，不附带账号或 Cookie。只在内存保留当前一份歌词。 |
| 系统音量与屏幕亮度 | 从 1.16.5 起，Nook 不再监听系统音量、静音或屏幕亮度变化。 | 使用 1.16.4 时，可在菜单栏关闭「音量与亮度动画」。 |
| 版本更新 | 默认每天向 GitHub 请求一次公开发布记录。GitHub 会收到 IP 地址和常规请求信息。下载更新时请求对应版本和架构的 ZIP 与签名。启用空闲安装后会查询最近输入距今的秒数，不读取输入内容。 | 菜单栏可关闭自动检查。空闲自动安装默认关闭。 |
| 镜子 | 点击后才请求相机。仅预览，不保存画面，不需要麦克风。 | 关闭镜子或收起面板即可停止。 |

**临时文件与外部操作**　截图识别通过本机 Vision 完成。拖出或投送截图时，Nook 可以生成临时文件供接收方读取，传输结束后安排清理，异常退出可能留下文件。清空历史不会删除接收方的副本。压缩、解压、转换和合并会写入新文件。点击会议链接、隔空投送和跨设备剪贴板由其他应用或 Apple 系统服务处理。

**停用与移除**　退出面板后可移除应用。系统权限可在「系统设置 → 隐私与安全性」管理。删除应用不会自动移除偏好、待办文件、已生成的文件、日程和提醒事项。不同构建可能共用同一个待办文件，清理前请保留需要的数据。

## English summary

- **Hover to quit** registers Command-Q with macOS only while the pointer is on a visible island. Nook does not log keystrokes or pointer movement. This shortcut requires no Input Monitoring or Accessibility permission.
- **Menu bar clearance** uses local and global mouse events to detect the menu bar on a notched display. Locations are processed locally and never stored or uploaded. Disable clearance in appearance settings or hide Nook to remove these monitors.

- **Clipboard and screenshots** are enabled by default. Only new items after startup or resume are eligible. Text and images have separate in-memory limits of 20 items each, with budgets of 2 MiB and 10 MiB respectively. Confidential markers help filter some items. Unmarked secrets may still be collected. Pause either tab before copying them. Clear each tab separately or quit to clear both.
- **Global search** matches shelf names, saved group names and member filenames, to-do titles, clipboard text and links, and text in staged images. Group search uses the saved names without opening files. With a query in All or Screenshots, local Vision processes one image at a time. Nook keeps no persistent search index, queries or OCR results. Closing search cancels pending work and discards temporary results. Selecting a clipboard hit copies the full item to the system clipboard. The menu bar can disable the system-registered Shift-Command-Space shortcut.
- **File shelf and downloads.** Shelf references live in memory. Download alerts watch new changes at the top level of the system Downloads directory by default. Turn them off in the menu bar. Automatic staging is separately opt-in under Shelf settings. It remembers the selected folder path, listens for new entries and keeps up to 12 automatic references in memory. Removing a reference leaves the original intact. Renaming changes the original. File conversions and archives create persistent outputs.
- **Mac health alerts.** On ordinary desktops, Nook listens for memory pressure and periodically reads system CPU counters, home volume capacity and available foreground-class app names, process identifiers and main process memory footprints. Samples stay in local memory. Muting system alerts under notification priorities stops sampling.
- **Reminders and calendars.** Local tasks and link identifiers live at `~/Library/Application Support/Nook/todos.json`. Reminder sync is enabled by default, subject to permission. Deleting a linked task while sync is active deletes its system reminder. The calendar integration reads today's events and looks for meeting links. Confirmed edits affect system data. Account providers may sync changes or notify attendees. Use the ellipsis menu to disable each integration.
- **Codex.** Status monitoring is enabled by default. Nook queries local SQLite databases in read-only mode for activity and unread status. It queries names, titles and dates when you open the panel's thread list. Pending thread and turn IDs are stored in preferences under a key that includes the local configuration path. Disable background monitoring via the menu bar. Opening the list manually still reads the index.
- **Playback and devices.** The app uses local media metadata, cover art and battery readings. Clicking expanded artwork can activate the running player. Opening the output menu requests the available audio routes locally. Choosing a device changes the Mac’s default audio output. Device identifiers and lists are not saved. Audio levels use player output without saving audio. The optional media-key fallback may require Accessibility access. Disable both features in the ellipsis menu. The menu bar has separate battery and connection alert controls.
- **Saved groups and lyrics.** Named groups store paths in `~/Library/Application Support/Nook/groups.json`. Imported LRC files are copied to `Lyrics/` alongside it. Delete groups via the folder menu or the current song's local copy via the lyrics menu.
- **NetEase lyrics.** Off by default. When enabled, Nook matches the current title, artists and duration against the desktop player's local track and playback tables. If there is no local LRC, Nook requests text from `music.163.com` with the numeric song ID and standard connection details, without account data or cookies. Results stay in memory. Disable the option in the lyrics submenu.
- **Favorites** are user-initiated. Nook uses Accessibility for NetEase Music's Like menu or Automation for Apple Music's favorite property. The player may sync the change with your account. Separate local favorites store only title, subtitle and source app identifier in `favorites.json` under Application Support/Nook. Remove them from the cover menu.
- **Smart drop** processes files locally. Generated copies live in `~/Downloads/Nook`. Web shortcuts and QR codes contain the complete URL, including query parameters. Creating them requires no request to the target site.
- **Other lyric sources** are separately opt-in. QQ Music and KuGou send title and artist only to their own services, then request text using the returned identifiers. Apple Music uses macOS Automation to read the current track's title, artist, duration and lyrics locally. Apple Music fallback, Spotify and browsers have separate switches for sending title and artist to LRCLIB. Browser metadata can include video titles and private windows. Online lookups require an expanded panel with no matching local LRC. They send standard connection details without account data or cookies. Duration checks are local. Preferences retain up to 64 timing offsets keyed by hashes of title and artist.
- **System indicators.** Starting with 1.16.5, Nook no longer monitors system volume, mute or display brightness changes. In 1.16.4, you can turn off these notifications in the menu bar.
- **Updates.** Daily checks request the public GitHub release feed by default. GitHub receives standard connection information including your IP address. Downloads request a versioned ZIP and signature for your architecture. Optional idle installation checks elapsed time since input without collecting input contents. Both switches are in the menu bar.
- **Camera and OCR.** The mirror starts on demand and stops when closed or collapsed. It does not record video or use the microphone. Vision processes text on-device.
- **External actions.** Dragging or sharing images can create temporary files. Cleanup is scheduled after transfer. An abnormal exit may leave files behind. Other apps can keep copies. AirDrop, Universal Clipboard, calendar providers and meeting links involve system services or other apps.
- **Removal.** Quit and remove the app. You can review permissions in System Settings → Privacy & Security. Preferences, local tasks, system events, reminders and exported files can remain. Back up data before deleting it, especially when multiple builds share the same task file.
