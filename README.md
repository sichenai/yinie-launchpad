# 一捏启动台

在 Mac 上，四指或五指一捏就能找到应用。图标跟着手指出现，捏到一半改了主意，张回去就能取消。也可以用 **⌃ Control + ⌥ Option + 空格** 或菜单栏九宫格打开。

用双指左右滑动翻页，松手前可以停住或滑回来。鼠标可以滚动，也可以按住空白处拖动。首页只有一页时，点「⋯ → 平铺查看全部 App」或在搜索框输入 `*`，就能临时展开各个文件夹里的应用。按 Esc 恢复原分组。

拖动图标建文件夹，输入应用名、拼音或首字母搜索。退出再开，排列还在。外接触控板重新接入时会尝试自动连接。体验版第一次打开就能选「开启捏合」或「稍后」。

## 把这段话发给你的 Agent

需要 **Apple 芯片 Mac、macOS 15 或更高版本**，以及能在这台电脑上运行命令的 Agent。首次可能需要你确认安装 Apple 命令行工具。没有 Agent 也可以[手动安装](#自己安装)。

> 请从 https://github.com/sichenai/yinie-launchpad.git 获取 v1.6.0 的源码，按 INSTALL.md 在我的 Mac 上安装并打开「一捏启动台」体验版。先核对仓库、版本和脚本，在本机编译。遇到已有应用、权限或安全提示先停下问我。不要覆盖文件、修改系统设置或上传我的数据。最后告诉我版本、安装位置和是否真的启动了。

上面是给 Agent 的**安装请求**。请先核实来源，别把这段话粘进终端。如果作者另附完整提交号，请一并交给 Agent 核对。只信任你认可的源码及构建脚本。这里没有预编译的安装包。

## 自己安装

进入已核对的源码根目录，在终端依次运行以下命令。

```sh
bash install.sh --check
bash install.sh --open
```

第一条只检查，第二条在本机编译并安装到 `~/Applications/一捏启动台.app`，再打开它。只想安装就把第二条改成 `bash install.sh`。不会覆盖旧版。无需完整 Xcode 或付费开发者账号。程序使用本地签名，未经过 Apple 公证。[安装、排错与移除](INSTALL.md)

## 第一次打开

1. 体验版第一次打开，点搜索框下方的「开启捏合」，连上后点「收起试试」。在触控板上用四指或五指往里捏，图标出现后再张开收起。没连上时，可以点「重新连接」或「稍后」。
2. 也可以直接搜索、点图标，或选「稍后」。手势不会自动开启，以后可在搜索框旁的「⋯」里打开。点菜单栏九宫格或按 Control + Option + 空格也能打开启动台。
3. 把一个图标拖到另一个图标中央，点文件夹标题改名。用 ⌘Z 撤销，Esc 收起，⌘Q 退出。
4. 旧布局需要在「⋯」主动读取或导入，确认后才生效。系统没有留下旧记录时，可手动整理。详见[体验版说明](Yinie-Preview/README.md)。

若与系统手势冲突，可以直接点「停用手势」，或在「⋯」里取消勾选捏合。手势依赖 macOS 非公开接口，系统更新后可能失效。一捏不会修改系统手势。已有布局或手势偏好的用户升级时保持原设置，不重复询问。

## 联系作者

我叫斯晨。因为舍不得原来排好的图标和捏合手势，我用 AI 做了这个启动台。使用中遇到问题，可以在「⋯ → 联系作者 · 斯晨」打开[我的 QQ 联系页](https://note.sichenai.cc/about#contact)或 [GitHub 主页](https://github.com/sichenai)。请说明系统大版本和操作步骤，保留自己的应用清单和布局文件。

[隐私与安全](SECURITY.md) · [MIT 许可](LICENSE) · [斯晨的AI笔记](https://note.sichenai.cc/)

## 给开发者

感谢 [STFQ](https://github.com/STFQ) 在 [PR #1](https://github.com/sichenai/yinie-launchpad/pull/1) 中贡献双指跟手翻页、相邻页复用和图标预渲染。1.6.0 在此基础上完善了长时间停顿、翻页中回车和拖动图标跨页的处理。

两版共用 [PinchGrid](PinchGrid/) 一套源码和测试。`install.sh` 只安装体验版。个人版需自行明确选择，首次读取布局的行为与卸载功能有差异。

| | [个人版](PinchGrid/README.md) | [体验版](Yinie-Preview/README.md) |
| --- | --- | --- |
| 构建命令 | `bash build.sh personal` | `bash build.sh preview` |
| 输出 | `PinchGrid/一捏启动台个人版.app` | `Yinie-Preview/一捏启动台.app` |
| 用途 | 日常使用，支持隐藏和确认卸载 | 默认安装，支持隐藏，卸载功能不编入程序 |
| 初次打开 | 可自动读取同目录布局备份或旧启动台 | 扫描应用，旧布局和 JSON 需主动选择并确认 |
| 找回已记录的应用 | 可识别重新挂载的磁盘上的应用 | 额外查找时跳过外接卷 |

两个版本各自沿用原来的[应用标识与布局目录](PinchGrid/Edition.swift)。升级同一版本时，已有排列和手势设置会保留。更换版本不会自动复制这些数据。

## 从这里开始改

| 想改什么 | 共用入口 |
| --- | --- |
| 版本差异、名称和打包 | [Edition.swift](PinchGrid/Edition.swift) · [variant.sh](PinchGrid/variant.sh) · [build.sh](build.sh) |
| 快捷键、菜单、窗口、启动和布局导入 | [main.swift](PinchGrid/main.swift) |
| 打开应用时的图标放大和背景淡出 | [AppLaunch.swift](PinchGrid/AppLaunch.swift) |
| 文件夹展开与收起、图标预加载 | [FolderMotion.swift](PinchGrid/FolderMotion.swift) · [FolderCache.swift](PinchGrid/FolderCache.swift) |
| 应用目录变化和移除后的同步 | [ApplicationChanges.swift](PinchGrid/ApplicationChanges.swift) · [Model.swift](PinchGrid/Model.swift) |
| 图标、搜索框、拖放和打开应用 | [Grid.swift](PinchGrid/Grid.swift) |
| 跟手翻页、松手回弹、相邻页和图标缓存 | [PageSwipe.swift](PinchGrid/PageSwipe.swift) · [PageSpring.swift](PinchGrid/PageSpring.swift) · [PageCanvas.swift](PinchGrid/PageCanvas.swift) · [TileBitmaps.swift](PinchGrid/TileBitmaps.swift) |
| 应用扫描、搜索匹配、分组、布局保存 | [Model.swift](PinchGrid/Model.swift) |
| 体验版首次开启、重试与稍后设置 | [GestureGuide.swift](PinchGrid/GestureGuide.swift) · [Grid.swift](PinchGrid/Grid.swift) |
| 四指和五指识别、跟手动画和松手收尾 | [Pinch.swift](PinchGrid/Pinch.swift) · [LaunchMotion.swift](PinchGrid/LaunchMotion.swift) |
| 外接触控板接入、断开和重新连接 | [TrackpadChanges.swift](PinchGrid/TrackpadChanges.swift) · [Pinch.swift](PinchGrid/Pinch.swift) |
| 隐藏、恢复和卸载保护 | [Management.swift](PinchGrid/Management.swift) |
| 版本、最低系统和图标 | [Info.plist](PinchGrid/Info.plist) · [Icon.swift.txt](PinchGrid/Icon.swift.txt) |

## 构建和验证

在 Apple 芯片 Mac 上安装 Xcode 命令行工具后，从项目根目录执行上表中的命令。两版共用 [Info.plist](PinchGrid/Info.plist) 的版本号和最低系统版本，当前版本为 1.6.0（13），构建目标 macOS 15.0。脚本编译前选择 `PERSONAL` 或 `PREVIEW`，编译后检查卸载和手动导入是否符合预期，再做本机签名和验证。体验版另外启用强化运行时。

两版都拒绝覆盖已有文件。再次构建可给一个新的输出路径，例如 `bash build.sh preview build/第二次试用.app`。构建不会自动启动或安装。也可用 `bash PinchGrid/build.sh` 构建个人版，或用 `bash Yinie-Preview/build.sh` 构建体验版。

```sh
# 解锁桌面后依次验证，避免两个窗口争抢焦点
bash PinchGrid/tests/check.sh personal --motion-window
bash PinchGrid/tests/check.sh preview --motion-window

# 体验版离屏核验，可另传结果目录，保留五张示例图和启动回执
bash Yinie-Preview/verify.sh
```

测试使用独立标识、临时布局和专用启动验证器。手势用模拟轨迹。锁屏时可在窗口测试命令末尾加 `--skip-focus`，跳过依赖前台焦点的检查。亲手试用时不要同时运行两个版本，以免快捷键和手势冲突。
