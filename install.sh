#!/bin/bash
# Local, first-time, single-user install. Fetch and review the source separately.
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
umask 077
usage() { echo '用法：bash install.sh [--check | --open]。默认只安装，--check 只检查，--open 安装并打开。'; }
stop() { echo "$1" >&2; exit 1; }
[[ $# -le 1 ]] || { usage >&2; exit 64; }
mode=install
if [[ $# == 1 ]]; then
    case "$1" in
        --check) mode=check ;;
        --open) mode=open ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 64 ;;
    esac
fi
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || stop '需要 Apple 芯片 Mac。请使用原生终端，勿通过 Rosetta 运行。'
[[ $EUID -ne 0 ]] || stop '请以当前普通用户身份运行，无需管理员权限。'
[[ ${HOME:-} == /* && -d "$HOME" && -O "$HOME" && "$HOME" != / && ! -L "$HOME" ]] || stop '请检查当前用户的主目录。'
cd -P "$(dirname "$0")"
for input in build.sh PinchGrid/Info.plist PinchGrid/variant.sh PinchGrid/Icon.swift.txt PinchGrid/*.swift Installer/Finish.swift; do
    [[ -f "$input" && ! -L "$input" ]] || stop "缺少源码或发现符号链接：$input"
done
[[ ! -L PinchGrid && ! -L Installer ]] || stop '源码目录不能是符号链接。'
minimum=$(plutil -extract LSMinimumSystemVersion raw PinchGrid/Info.plist)
version=$(plutil -extract CFBundleShortVersionString raw PinchGrid/Info.plist)
[[ $(sw_vers -productVersion | cut -d. -f1) -ge ${minimum%%.*} ]] || stop "需要 macOS $minimum 或更高版本。"
if ! xcode-select -p >/dev/null 2>&1 || ! xcrun --find swiftc >/dev/null 2>&1 ||
   ! xcrun --sdk macosx --show-sdk-path >/dev/null 2>&1; then
    stop '缺少可用的 Apple 命令行工具或 macOS SDK。请确认后用 xcode-select --install 从系统安装，完成后重试。'
fi
apps="$HOME/Applications"
name=一捏启动台.app
target="$apps/$name"
[[ ! -L "$apps" ]] || stop '个人应用程序目录是符号链接，停止安装。'
if [[ -e "$apps" ]]; then
    [[ -d "$apps" && -O "$apps" && -w "$apps" ]] || stop '个人应用程序目录不可用，请检查目录归属和写入权限。'
fi
for dir in "$apps" /Applications; do
    for existing in "$dir/$name" "$dir/轻启体验版.app"; do
        if [[ -e "$existing" || -L "$existing" ]]; then
            stop "已存在 $existing 。未覆盖，请先核对版本和布局。"
        fi
    done
done
echo "检查通过。一捏启动台 ${version}（体验版）将安装到 $target"
if [[ $mode == check ]]; then exit 0; fi

# An exclusive rename on the destination volume publishes a complete, verified app.
if [[ ! -d "$apps" ]]; then mkdir "$apps"; fi
stage=$(mktemp -d "$apps/.yinie.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP
app="$stage/$name"
export CLANG_MODULE_CACHE_PATH="$stage/cache"
/bin/bash build.sh preview "$app"
codesign --verify --deep --strict "$app"
xcrun swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" Installer/Finish.swift "$app" "$version" "$mode"
