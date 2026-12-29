# 隐私与权限 · Privacy and permissions

Nook 没有账户、分析服务或自己的云端。下表说明哪些信息会留在 Mac 上，哪些操作会交给系统或其他应用。具体权限提示取决于 macOS 版本和已有授权。

Nook has no account service, analytics SDK or cloud backend. Data stays on the Mac unless an operation involves a system service, a synced account, another app or a destination you choose. System prompts vary by macOS version and prior permissions.

## 默认行为与控制方式

| 功能 | 读取和保存的内容 | 如何控制 |
| --- | --- | --- |
| 剪贴板和截图 | 默认开启。记录启动或恢复后新复制的文字、链接和图片。文字和图片各限 20 条，内存预算分别为 2 MiB 和 10 MiB。跳过部分标记为保密、临时或自动生成的数据，无法识别所有敏感信息。 | 在「托盘 → 截图」或「剪贴板」中暂停，两者共用开关。垃圾桶只清空当前页。退出可清空两页。 |
| 文件与下载 | 暂存仅保留文件位置。下载提醒默认监听系统「下载」目录顶层的新变化，检查文件名、大小、时间和来源标记。 | 在菜单栏关闭「下载完成提醒」。移除暂存项保留原文件，重命名会修改原件。 |
| 待办与日历 | 待办和关联标识写入 `~/Library/Application Support/Nook/todos.json`。提醒事项同步默认开启，需要系统授权。日历可读取当日事件及其中的会议链接。 | 在「…」分别关闭同步或停止读取日历。删除关联待办会同步删除系统提醒，确认删除日程会修改系统日历。账户服务可能同步到其他设备或通知参与者。 |
| Codex | 状态提醒默认开启。从本机 Codex 数据库只读查询任务状态和未读标记，打开会话页时查询标题与时间。偏好设置保存待查看的会话和任务标识，键名包含配置目录路径。 | 在菜单栏关闭「Codex 状态与完成提醒」可停用后台监听。手动打开会话页仍会查询本地索引。点击会话由系统打开 Codex。 |
| 播放器与耳机 | 读取系统播放信息、封面和设备报告的电量。实时音柱在本机处理播放器输出，不保存音频。备用媒体键可能需要辅助功能权限。 | 「…」可关闭实时音柱和备用媒体键。菜单栏可分别关闭耳机连接提醒和常驻电量。 |
| 镜子 | 点击后才请求相机。仅预览，不保存画面，不需要麦克风。 | 关闭镜子或收起面板即可停止。 |

**临时文件与外部操作**　截图识别通过本机 Vision 完成。拖出或投送截图时，Nook 可以生成临时文件供接收方读取，传输结束后安排清理，异常退出可能留下文件。清空历史不会删除接收方的副本。压缩、解压、转换和合并会写入新文件。点击会议链接、隔空投送和跨设备剪贴板由其他应用或 Apple 系统服务处理。

**停用与移除**　退出面板后可移除应用。系统权限可在「系统设置 → 隐私与安全性」管理。删除应用不会自动移除偏好、待办文件、已生成的文件、日程和提醒事项。不同构建可能共用同一个待办文件，清理前请保留需要的数据。

## English summary

- **Clipboard and screenshots** are enabled by default. Only new items after startup or resume are eligible. Text and images have separate in-memory limits of 20 items each, with budgets of 2 MiB and 10 MiB respectively. Confidential markers help filter some items. Unmarked secrets may still be collected. Pause either tab before copying them. Clear each tab separately or quit to clear both.
- **File shelf and downloads.** Shelf references live in memory. Download alerts watch new changes at the top level of the system Downloads directory by default. Turn them off in the menu bar. Removing a reference leaves the original intact. Renaming changes the original. File conversions and archives create persistent outputs.
- **Reminders and calendars.** Local tasks and link identifiers live at `~/Library/Application Support/Nook/todos.json`. Reminder sync is enabled by default, subject to permission. Deleting a linked task while sync is active deletes its system reminder. The calendar integration reads today's events and looks for meeting links. Confirmed edits affect system data. Account providers may sync changes or notify attendees. Use the ellipsis menu to disable each integration.
- **Codex.** Status monitoring is enabled by default. Nook queries local SQLite databases in read-only mode for activity and unread status. It queries names, titles and dates when you open the panel's thread list. Pending thread and turn IDs are stored in preferences under a key that includes the local configuration path. Disable background monitoring via the menu bar. Opening the list manually still reads the index.
- **Playback and devices.** The app uses local media metadata, cover art and battery readings. Audio levels use player output without saving audio. The optional media-key fallback may require Accessibility access. Disable both features in the ellipsis menu. The menu bar has separate battery and connection alert controls.
- **Camera and OCR.** The mirror starts on demand and stops when closed or collapsed. It does not record video or use the microphone. Vision processes text on-device.
- **External actions.** Dragging or sharing images can create temporary files. Cleanup is scheduled after transfer. An abnormal exit may leave files behind. Other apps can keep copies. AirDrop, Universal Clipboard, calendar providers and meeting links involve system services or other apps.
- **Removal.** Quit and remove the app. You can review permissions in System Settings → Privacy & Security. Preferences, local tasks, system events, reminders and exported files can remain. Back up data before deleting it, especially when multiple builds share the same task file.
