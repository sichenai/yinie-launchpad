import AppKit

#if PERSONAL
enum UninstallIssue:LocalizedError {
    case missing,protected,running,changed,outside
    var label:String {
        switch self {
        case .missing:return "未找到 App，无法卸载"
        case .protected:return "系统或受保护的 App 不可卸载"
        case .running:return "请先退出 App 再卸载"
        case .changed:return "应用已改变，请刷新后重试"
        case .outside:return "请在访达中管理此 App"
        }
    }
    var errorDescription:String? {label}
}
struct UninstallTarget:Equatable {
    let key:String
    let url:URL
    let identifier:String
    let volume:UInt64
    let inode:UInt64
    let modified:Date
}
extension Library {
    // Re-read the bundle on disk, independently of titles in the user's layout.
    func uninstallTarget(_ key:String) throws -> UninstallTarget {
        let fm=Foundation.FileManager.default
        guard layout.apps.contains(where:{$0.id==key && $0.hidden != true}),
              let url=urls[key],url.isFileURL,url.pathExtension=="app",
              fm.fileExists(atPath:url.path) else {throw UninstallIssue.missing}
        let path=url.path
        let real=url.resolvingSymlinksInPath()
        if real.path.hasPrefix("/System/") || path.hasPrefix("/System/") ||
            path=="/Applications/Safari.app" || real.path==Bundle.main.bundleURL.resolvingSymlinksInPath().path ||
            Edition.isLauncher(key) {throw UninstallIssue.protected}
        var roots=["/Applications",fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        #if CHECKS
        roots.append(storeDir.appendingPathComponent("Fixtures").path)
        #endif
        guard roots.contains(where:{path.hasPrefix($0+"/")}),path==real.path,
              path==url.standardizedFileURL.path,
              !url.deletingLastPathComponent().pathComponents.contains(where:{$0.lowercased().hasSuffix(".app") || $0.hasPrefix(".")}) else {throw UninstallIssue.outside}
        let attrs=try fm.attributesOfItem(atPath:path)
        let plist=url.appendingPathComponent("Contents/Info.plist")
        guard (attrs[.type] as? FileAttributeType) == .typeDirectory,
              let volume=attrs[.systemNumber] as? NSNumber,
              let inode=attrs[.systemFileNumber] as? NSNumber,
              let modified=attrs[.modificationDate] as? Date,
              plist.resolvingSymlinksInPath().path==plist.path,
              let data=try? Data(contentsOf:plist),
              let info=try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String:Any],
              let identifier=info["CFBundleIdentifier"] as? String,
              !Edition.isLauncher(identifier),identifier != "com.apple.Safari",
              Self.layoutIdentifier(identifier,at:url,known:[key])==key,
              (info["CFBundlePackageType"] as? String ?? "APPL")=="APPL",
              let executable=info["CFBundleExecutable"] as? String,!executable.isEmpty,!executable.contains("/"),
              fm.isExecutableFile(atPath:url.appendingPathComponent("Contents/MacOS/"+executable).path)
        else {throw UninstallIssue.changed}
        if NSWorkspace.shared.runningApplications.contains(where:{ app in
            guard !app.isTerminated,let launched=app.bundleURL?.resolvingSymlinksInPath().path else {return false}
            return launched==real.path || launched.hasPrefix(real.path+"/")
        }) {throw UninstallIssue.running}
        return UninstallTarget(key:key,url:url,identifier:identifier,volume:volume.uint64Value,inode:inode.uint64Value,modified:modified)
    }
    // Only the confirmed .app goes to Trash. No delete fallback, data or support files.
    @discardableResult func moveConfirmedAppToTrash(_ target:UninstallTarget) throws -> URL? {
        guard try uninstallTarget(target.key)==target else {throw UninstallIssue.changed}
        #if CHECKS
        // A test binary must be unable to trash an installed application.
        guard target.url.path.hasPrefix(storeDir.appendingPathComponent("Fixtures").path+"/"),
              target.identifier.hasPrefix("local.pinchgrid.fixture.") else {throw UninstallIssue.outside}
        #endif
        var result:NSURL?
        try Foundation.FileManager.default.trashItem(at:target.url,resultingItemURL:&result)
        #if CHECKS
        lastTestTrashURL=result as URL?
        #endif
        let id=target.key
        layout.removeApp(id)
        urls[id]=nil;icons[id]=nil;terms[id]=nil
        // Undo must never revive a shortcut to an app just moved to Trash.
        for i in history.indices {history[i].removeApp(id)}
        return result as URL?
    }
}
#endif
extension Grid {
    func setHidden(_ hidden:Bool,for key:String?) {
        guard !hidden || key != nil else {return}
        let before=lib.layout
        if let key=key {change {$0.setHidden(hidden,for:key)}}
        else {
            let available=lib.visibleHiddenApps
            change {layout in
                for app in available {layout.setHidden(false,for:app.id)}
            }
        }
        guard lib.layout != before,lib.writeError==nil else {return}
        if hidden {notice("已隐藏，可在「⋯」中恢复")}
        else {notice(key==nil ? "已恢复所有隐藏的 App":"已恢复显示")}
    }
    #if PERSONAL
    func uninstallAlert(_ target:UninstallTarget)->NSAlert {
        let alert=NSAlert()
        alert.alertStyle = .warning
        let name=target.url.deletingPathExtension().lastPathComponent
        alert.messageText="要卸载「\(name)」吗？"
        alert.informativeText="只将以下应用移到废纸篓，保留个人文件和设置。\n\n\(target.url.path)\n\n如需恢复，请在清空废纸篓前将应用放回原处。"
        if let t=lib.layout.apps.first(where:{$0.id==target.key}) {alert.icon=lib.icon(t)}
        let cancel=alert.addButton(withTitle:"取消")
        let confirm=alert.addButton(withTitle:"移到废纸篓")
        confirm.hasDestructiveAction=true
        confirm.keyEquivalent=""
        cancel.keyEquivalent="\r"
        alert.window.defaultButtonCell=cancel.cell as? NSButtonCell
        alert.window.level = .popUpMenu
        return alert
    }
    func confirmUninstall(_ key:String) {
        let wasModal=modal
        modal=true;defer {
            modal=wasModal
            if window?.isVisible==true {
                window?.makeKeyAndOrderFront(nil)
                if folder==nil {window?.makeFirstResponder(search)}
            }
        }
        do {
            let target=try lib.uninstallTarget(key)
            let alert=uninstallAlert(target)
            guard alert.runModal() == .alertSecondButtonReturn else {return}
            try lib.moveConfirmedAppToTrash(target)
            changed()
            if lib.writeError==nil {notice("已移到废纸篓，可在废纸篓中恢复")}
            else {notice("已移到废纸篓，布局保存失败")}
        } catch {
            let message=NSAlert()
            message.messageText="未能卸载 App"
            message.informativeText=error.localizedDescription
            message.addButton(withTitle:"知道了")
            let file=lib.urls[key]
            if file != nil {message.addButton(withTitle:"在访达中显示")}
            message.window.level = .popUpMenu
            if message.runModal() == .alertSecondButtonReturn,let file=file {
                dismiss?();NSWorkspace.shared.activateFileViewerSelecting([file])
            }
        }
    }
    #endif
}
