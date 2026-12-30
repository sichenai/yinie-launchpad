# 用 Agent 安装一捏启动台

适用于 Apple 芯片 Mac，最低构建目标 macOS 15.0。首次安装默认选择体验版，不含卸载其他 App 的功能。你可以读完下面的操作再决定是否授权。一般不需要管理员权限。

## 给用户

复制[首页的那段话](README.md#把这段话发给你的-agent)给能操作本机的 Agent。它负责取回源码、检查、编译和安装。代码在你的 Mac 上运行，请确认你信任来源。纯网页聊天工具如果不能操作本机，无法替你安装。

第一次可能看到 Apple 命令行工具的安装窗口。先核实来源，再由你自己同意许可和安装。等系统提示完成后，告诉 Agent 继续。工具齐全时无需安装完整 Xcode。[Apple 安装说明](https://developer.apple.com/documentation/xcode/installing-the-command-line-tools)

## 给 Agent

以下步骤只在用户要求安装时执行。用户若只问可行性或要求检查，请到相应步骤为止。不要代替用户同意系统许可。

1. 在目标 Mac 上检查 `uname -sm`、`sw_vers -productVersion`、`xcode-select -p` 和 `xcrun --find swiftc`。应为 Darwin arm64、macOS 15 或更高版本。缺开发工具时解释原因，用户同意后可运行 `xcode-select --install`，等待用户完成系统弹窗。没有权限时停止，不要改安全设置。
2. 从用户认可的来源获取固定版本。下例仅用于官方仓库已经发布 v1.5.2 的情况。若用户给的是本地 Git 仓库或 bundle，只使用给定的本地来源，不联网。若作者另附完整提交号，必须逐字核对。不要在找不到指定版本时换到主分支或搜索其他镜像。

```sh
work="$(mktemp -d "${TMPDIR:-/tmp}/yinie-source.XXXXXXXX")" || exit 1
git clone --no-checkout --no-recurse-submodules -- https://github.com/sichenai/yinie-launchpad.git "$work/source" || exit 1
cd "$work/source" || exit 1
git remote get-url origin
git rev-parse --verify 'refs/tags/v1.5.2^{commit}'
```

3. 核对来源和提交号后再检出。确认工作区无额外文件、未改动。仅有标签时要说明没有独立校验来源。发现差异就停止。

```sh
git checkout --detach 'refs/tags/v1.5.2^{commit}' || exit 1
git rev-parse HEAD
git status --porcelain --untracked-files=all
```

4. 检查 `install.sh`、`Installer/Finish.swift`、`build.sh`、`PinchGrid/variant.sh`、`PinchGrid/Icon.swift.txt` 和即将运行的应用源码。生成图标也会执行 Swift 代码。安装过程不需要下载二进制、外发数据、配置密钥、改系统手势、写登录项、清除下载标记或关闭安全保护。若有任何意外操作就停下来说明。
5. 在检出的项目根目录执行以下操作。只接受体验版。检查失败或已有同名应用时不要覆盖或删除。用户只要求安装、没有要求打开时，第二行改成 `bash install.sh`。

```sh
bash install.sh --check || exit 1
bash install.sh --open || exit 1
```

6. 从安装位置复核。应用标识应与 [variant.sh](PinchGrid/variant.sh) 中体验版的 `bundle_id` 一致，版本应为 `1.5.2`。检查本地签名完整性。若要求启动，应同时拿到安装程序核对过的目标路径和进程号。不要把成功编译当作安装成功，也不要把复制成功当作已打开。请告诉用户实际版本、位置，以及哪一步需要人工确认。

```sh
app="$HOME/Applications/一捏启动台.app"
plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist"
codesign --verify --deep --strict "$app"
```

完成后只清理本次新建的临时源码目录，保留用户原有的仓库、安装和布局。请把首次选择留给用户。想试手势可点「开启捏合」→「收起试试」，再用四指或五指捏合打开。点「稍后」或直接搜索也能用，之后可从「⋯」开启。

## 卡在哪一步

| 现象 | 怎么办 |
| --- | --- |
| 下载失败或版本不一致 | 核实原始链接和指定版本。不要换一个同名项目。 |
| Apple 芯片却提示架构不符 | 检查终端是否以 Rosetta 模式运行。Intel Mac 暂不支持。 |
| 提示主目录或应用程序目录不可写 | 先检查本机 Agent 是否获得用户目录写入权限。无需使用 sudo。 |
| 已有同名应用、旧体验版或符号链接 | 安装程序会停止。先核对位置和版本，保留原件。 |
| 安装成功但没有打开 | 在访达的「前往文件夹」输入 `~/Applications`。若系统阻止，请停下并核对来源，保留系统安全保护。[Apple 安全说明](https://support.apple.com/zh-cn/102445) |
| 看不到首次提示 | 已有布局或手势设置时不再询问。点搜索框旁的「⋯」设置捏合。 |
| 捏合没有反应 | 确认手势已开。未连接时接好触控板，点「重新连接」。如果系统也响应，可停用一捏的手势。 |
| 快捷键冲突 | 用菜单栏九宫格。避免同时运行个人版和体验版。 |

## 升级和退出

当前脚本专门处理首次安装。需要升级时，先从「⋯」导出布局，退出应用，把旧 App 单独保留到应用程序目录以外，再安装新版本。保留原来的数据目录。想回到旧版本时先退出新版本，换回备份的 App。

按 ⌘Q 退出，再把 `~/Applications/一捏启动台.app` 移到废纸篓即可移除应用。移除应用会保留[体验版布局和设置](Yinie-Preview/README.md#哪些数据留在本机)。不要让 Agent 为卸载 App 顺手删除布局、个人版数据或系统设置。
