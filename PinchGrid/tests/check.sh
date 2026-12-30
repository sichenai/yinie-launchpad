#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
source ./variant.sh
if [[ $# -gt 0 && $1 != -* ]]; then
    select_variant "$1"
    shift
else
    select_variant personal
fi
probe=0
if [[ $variant_flag == PREVIEW ]]; then probe=1; fi
for option in "$@"; do
    case "$option" in
        --motion-window) probe=1 ;;
        --skip-focus) ;;
        *) echo "不支持的测试选项 $option" >&2; exit 64 ;;
    esac
done
umask 077
# The uninstall guard rejects paths that change when canonicalized (such as /private/tmp).
mkdir -p "$PWD/test-data"
work=$(mktemp -d "$PWD/test-data/check.XXXXXXXX")
probeRoot=
cleanup() {
    rm -rf -- "$work"
    if [[ -n "$probeRoot" ]]; then rm -rf -- "$probeRoot"; fi
}
trap cleanup EXIT
cache="${CLANG_MODULE_CACHE_PATH:-$work/cache}"
if [[ $probe == 1 ]]; then
    # Give every run a distinct application identity. Keep the probe and its
    # receipt out of Documents so the helper needs no access to personal files.
    probeRoot=$(mktemp -d "${TMPDIR:-/tmp}/pinchgrid-probe.XXXXXXXX")
    export PINCHGRID_TEST_PROBE="$probeRoot/Probe.app"
    contents="$PINCHGRID_TEST_PROBE/Contents"
    mkdir -p "$contents/MacOS"
    plist="$contents/Info.plist"
    plutil -create xml1 "$plist"
    plutil -insert CFBundleIdentifier -string "local.pinchgrid.probe.$(uuidgen)" "$plist"
    plutil -insert CFBundleName -string Probe "$plist"
    plutil -insert CFBundleExecutable -string Probe "$plist"
    plutil -insert CFBundlePackageType -string APPL "$plist"
    plutil -insert LSBackgroundOnly -bool true "$plist"
    swiftc -parse-as-library -D OPEN_PROBE -module-cache-path "$cache" \
        tests/RealOpenChecks.swift -o "$contents/MacOS/Probe"
    codesign --force -s - "$PINCHGRID_TEST_PROBE"
fi
app="$work/Trial.app"
mkdir -p "$app/Contents/MacOS"
write_plist "$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string "$bundle_id.tests.$(uuidgen)" "$app/Contents/Info.plist"
swiftc -swift-version 5 -D "$variant_flag" -D CHECKS -module-cache-path "$cache" \
    *.swift tests/*.swift -o "$app/Contents/MacOS/$app_name"
codesign --force -s - "$app"
(cd "$work" && "$app/Contents/MacOS/$app_name" --check "$@")
if [[ $variant_flag == PREVIEW && -n "${YINIE_PREVIEW_EXPORT:-}" ]]; then
    mkdir "$YINIE_PREVIEW_EXPORT"
    cp "$work/first-run.png" "$work/retry.png" "$work/enabled.png" "$YINIE_PREVIEW_EXPORT/"
    cp "$work/grid.png" "$work/result.png" "$work/receipt.txt" "$YINIE_PREVIEW_EXPORT/"
fi
