# Sourced by the build and test scripts from PinchGrid/.
select_variant() {
    unset variant_flag bundle_id app_name output_dir
    case "${1:-}" in
        personal)
            variant_flag=PERSONAL
            bundle_id=$(plutil -extract CFBundleIdentifier raw Info.plist)
            app_name=$(plutil -extract CFBundleName raw Info.plist)
            output_dir=PinchGrid
            ;;
        preview)
            variant_flag=PREVIEW
            bundle_id=cc.sichenai.qingqi.preview
            app_name=一捏启动台
            output_dir=Qingqi-Preview
            ;;
        *)
            echo '请明确指定 personal 或 preview。' >&2
            return 64
            ;;
    esac
}

write_plist() {
    local target=$1
    cp Info.plist "$target"
    plutil -replace CFBundleIdentifier -string "$bundle_id" "$target"
    plutil -replace CFBundleName -string "$app_name" "$target"
    plutil -replace CFBundleDisplayName -string "$app_name" "$target"
    plutil -replace CFBundleExecutable -string "$app_name" "$target"
}
