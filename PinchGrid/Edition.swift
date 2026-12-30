import Foundation

#if (PERSONAL && PREVIEW) || (!PERSONAL && !PREVIEW)
#error("Select exactly one edition with build.sh personal or build.sh preview")
#endif

// A build chooses its own storage and startup policy. Preferences use the
// corresponding bundle identifier, never a user-controlled edition switch.
enum Edition {
    static let personalID = "local.pinchgrid.mac"
    // Keep the original preference domain and layout folder across display name changes.
    static let previewID = "cc.sichenai.qingqi.preview"
    static let name = Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? ProcessInfo.processInfo.processName
    static let title = name + " " + (Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "")
    #if PERSONAL
    static let identifier = personalID
    static let directory = "PinchGrid"
    static let snapshotName = "启动台布局.json"
    static let firstRun = "点搜索框旁的「⋯」开启四指或五指捏合"
    static let managementHelp = "右键应用可以隐藏或卸载。点「⋯ → 恢复隐藏的 App」可找回图标。卸载需确认，只将应用本体移到废纸篓。"
    #else
    static let identifier = previewID
    static let directory = "QingqiPreview"
    static let snapshotName = "一捏启动台布局.json"
    static let firstRun = "点图标打开 App，按 Esc 收起。点「⋯」找回旧布局或设置手势。"
    static let managementHelp = "点「⋯」可尝试读取本机旧启动台布局。你确认导入后，一捏启动台会先备份当前布局。右键可隐藏图标，点「⋯」可恢复。"
    #endif

    static func initialLayout(_ existing:Layout?,
                              beside app:URL = Bundle.main.bundleURL,
                              legacy:()->Layout? = Layout.legacy) -> Layout? {
        #if PERSONAL
        let backup = app.deletingLastPathComponent().appendingPathComponent(snapshotName)
        return existing ?? (try? Layout.read(backup)) ?? legacy()
        #else
        return existing
        #endif
    }

    static func isLauncher(_ id:String) -> Bool {
        id == personalID || id == previewID || id == "com.apple.launchpad.launcher"
    }

    static func canRestoreApp(at file:URL) -> Bool {
        #if PREVIEW
        return !file.path.hasPrefix("/Volumes/") && !file.resolvingSymlinksInPath().path.hasPrefix("/Volumes/")
        #else
        return true
        #endif
    }
}
