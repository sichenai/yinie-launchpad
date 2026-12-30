#!/bin/bash
set -euo pipefail
if [[ $# -lt 1 || $# -gt 2 ]]; then
    echo '用法：bash build.sh personal|preview [输出路径.app]' >&2
    exit 64
fi

caller=$PWD
root=$(cd "$(dirname "$0")" && pwd)
cd "$root/PinchGrid"
source ./variant.sh
select_variant "$1"
out=${2:-"$root/$output_dir/$app_name.app"}
[[ "$out" == /* ]] || out="$caller/$out"
if [[ -e "$out" || -L "$out" ]]; then echo '输出位置已经存在。请另选新路径。' >&2; exit 1; fi
if [[ $(uname -m) != arm64 ]]; then echo '仅支持 Apple 芯片，请确认终端没有通过 Rosetta 运行。' >&2; exit 1; fi
minimum=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
if [[ $(sw_vers -productVersion | cut -d. -f1) -lt ${minimum%%.*} ]]; then
    echo "需要 macOS $minimum 或更高版本。" >&2
    exit 1
fi
if ! xcrun --find swiftc >/dev/null 2>&1; then echo '需要 Apple 的 Xcode 命令行工具。' >&2; exit 1; fi

umask 077
temp=$(mktemp -d "${TMPDIR:-/tmp}/qingqi-build.XXXXXX")
trap 'rm -rf -- "$temp"' EXIT
app="$temp/$app_name.app"
mkdir -p "$temp/PinchGrid.iconset" "$app/Contents/MacOS" "$app/Contents/Resources"
write_plist "$app/Contents/Info.plist"
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$temp/cache}"
cp Icon.swift.txt "$temp/Icon.swift"
(cd "$temp"; xcrun swift Icon.swift)
cp "$temp/PinchGrid.icns" "$app/Contents/Resources/"
xcrun swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -file-prefix-map "$PWD=." \
    -swift-version 5 -O -target "arm64-apple-macos$minimum" -D "$variant_flag" \
    *.swift -o "$app/Contents/MacOS/$app_name"

# Check the optimized executable itself before it can leave the temporary folder.
LC_ALL=C strings -a "$app/Contents/MacOS/$app_name" > "$temp/strings"
if [[ $variant_flag == PREVIEW ]]; then
    if grep -Eq 'trashItemAtURL:|UninstallTarget|UninstallIssue' "$temp/strings" ||
       ! grep -Fxq 'importFromMac' "$temp/strings"; then
        echo '体验版的卸载或手动导入检查未通过，停止打包。' >&2
        exit 1
    fi
elif ! grep -Fq 'trashItemAtURL:' "$temp/strings" || grep -Fxq 'importFromMac' "$temp/strings"; then
    echo '个人版的卸载或导入检查未通过，停止打包。' >&2
    exit 1
fi
sign=(--force --sign -)
if [[ $variant_flag == PREVIEW ]]; then sign+=(--options runtime); fi
chmod 755 "$app/Contents/MacOS/$app_name"
codesign "${sign[@]}" "$app"
codesign --verify --deep --strict "$app"

# Claim a fresh destination even when two builds finish at the same time.
mkdir -p "$(dirname "$out")"
mkdir "$out"
mv "$app/Contents" "$out/"
printf '构建成功，尚未运行。\n%s\n' "$out"
