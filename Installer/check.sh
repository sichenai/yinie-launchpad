#!/bin/bash
# First-install safeguards. Only temporary homes. Never launch or replace any app.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/yinie-check.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
export HOME="$work/测试 用户" CFFIXED_USER_HOME="$work/测试 用户"
mkdir "$HOME"
apps="$HOME/Applications"
target="$apps/一捏启动台.app"
(
    cd PinchGrid
    source ./variant.sh
    select_variant preview
    [[ "$output_dir" == Yinie-Preview && "$app_name" == 一捏启动台 ]]
    for entry in README.md build.sh verify.sh; do
        [[ -f "../$output_dir/$entry" ]]
    done
    write_plist "$work/bundle.plist"
    [[ $(plutil -extract CFBundleDisplayName raw "$work/bundle.plist") == "$app_name" ]]
    [[ $(plutil -extract CFBundleExecutable raw "$work/bundle.plist") == "$app_name" ]]
)
echo 'PASS preview directory, entry points and installed name agree'
reject() {
    local expected=$1
    shift
    if /bin/bash install.sh "$@" > "$work/log" 2>&1 || ! grep -Fq "$expected" "$work/log"; then
        cat "$work/log" >&2; exit 1
    fi
    echo "PASS $expected"
}
reject '用法' --force
reject '用法' --check --open
/bin/bash install.sh --check
[[ ! -e "$apps" ]]
echo "PASS preflight did not create Applications"
mkdir "$work/outside"
ln -s "$work/outside" "$apps"
reject '符号链接' --check
[[ -z "$(ls -A "$work/outside")" ]]
unlink "$apps"
mkdir "$apps"
ln -s "$work/missing" "$target"
reject '未覆盖' --check
[[ -L "$target" && ! -e "$work/missing" ]]
unlink "$target"
mkdir "$target"
echo 'keep' > "$target/sentinel"
reject '未覆盖' --check
[[ $(cat "$target/sentinel") == keep ]]
mv "$target" "$apps/轻启体验版.app"
reject '未覆盖' --check
[[ $(cat "$apps/轻启体验版.app/sentinel") == keep ]]
echo "PASS existing apps kept"
