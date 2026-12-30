#if PREVIEW
import AppKit

func checkPreview(_ require:(Bool,String)->Void) {
    guard let probe=LaunchProbe(require) else {return}
    let fm=FileManager.default,work=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
    let backup=storeDir.appendingPathComponent("before-import.json")
    require(!fm.fileExists(atPath:storeFile.path) && !fm.fileExists(atPath:backup.path),"clean preview test profile")
    let lib=Library(nil)
    require(lib.layout.valid() && lib.urls["cc.sichenai.qingqi.preview"]==nil && lib.urls["local.pinchgrid.mac"]==nil,
            "initial scan excludes both launchers")

    // Exportable screenshots must never contain a user's wallpaper or third-party apps.
    let stock=Array(lib.layout.apps.filter {
        $0.id.hasPrefix("com.apple.") && lib.urls[$0.id]?.resolvingSymlinksInPath().path.hasPrefix("/System/Applications/")==true
    }.prefix(20))
    require(stock.count>=14,"built-in apps available for preview")
    let trigger=Tile(id:probe.id,title:"一捏验证器")
    let base=Layout(tiles:stock+[trigger])
    lib.layout=base;lib.urls[probe.id]=probe.app
    lib.save()
    require(lib.writeError==nil && (try? Layout.read(storeFile))==base,"preview layout saves and reloads")

    let preview=Session()
    let rect=NSRect(x:0,y:0,width:1420,height:895)
    let window=LauncherWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false
    defer {window.close()}
    let grid=Grid(lib:lib,rect:rect)
    window.grid=grid
    preview.lib=lib;preview.win=window;preview.grid=grid
    preview.motion=LaunchMotion(window:window,grid:grid)
    grid.launch={ [weak preview] tile,url in
        guard tile==trigger,url==probe.app else {return}
        preview?.launch(tile,at:url)
    }
    grid.reset()
    require(!preview.gesture,"preview gesture off by default")
    preview.configureMenu()
    require(preview.menu.items.contains{$0.title.contains("本机旧启动台")},"explicit legacy import menu")
    func capture(_ name:String) throws {
        guard !window.isVisible,grid.wallpaper==nil,lib.layout==base,
              grid.slice==base.tiles || grid.slice==[trigger],let view=window.contentView else {
            require(false,"unsafe preview screenshot");return
        }
        view.layoutSubtreeIfNeeded();view.displayIfNeeded()
        guard let rep=view.bitmapImageRepForCachingDisplay(in:view.bounds) else {
            require(false,"missing preview bitmap");return
        }
        view.cacheDisplay(in:view.bounds,to:rep)
        guard let png=rep.representation(using:.png,properties:[:]) else {
            require(false,"failed preview PNG encoding");return
        }
        try png.write(to:work.appendingPathComponent(name+".png"))
    }

    do {
        try capture("grid")
        var imported=base
        imported.move(stock[1].id,to:nil,before:stock[0].id,combine:true)
        let alert=preview.importAlert(imported)
        require(alert.buttons.map(\.title)==["保留现在的布局","导入"] &&
                alert.informativeText.contains("1 个文件夹"),"preview shows a summary and keeps the old layout by default")
        if CommandLine.arguments.contains("--motion-window") {
            let cancel=Timer(timeInterval:0.18,repeats:false){_ in NSApp.stopModal(withCode:.alertFirstButtonReturn)}
            RunLoop.main.add(cancel,forMode:.modalPanel)
            preview.applyImport(imported)
            require(lib.layout==base && lib.history.isEmpty && !fm.fileExists(atPath:backup.path) &&
                    (try? Layout.read(storeFile))==base,"cancel leaves the layout, undo history and backup untouched")
        }
        try lib.replaceFromImport(imported)
        let saved=lib.layout
        require((try? Layout.read(backup))==base && (try? Layout.read(storeFile))==saved,
                "preview import backs up the active layout before replacing it")
        require(saved.tiles.starts(with:imported.tiles),"preview import preserves folder and order")
        do {
            try lib.replaceFromImport(Layout(tiles:[]))
            require(false,"accepted invalid preview import")
        } catch {
            require(lib.layout==saved && (try? Layout.read(storeFile))==saved && (try? Layout.read(backup))==base,
                    "invalid preview import leaves layout and backup intact")
        }
        grid.undoEdit()
        require(lib.layout==base && (try? Layout.read(storeFile))==base,"undo restores previous preview layout")
        lib.urls[probe.id]=probe.app
        grid.reset()
        grid.search.stringValue=trigger.title;grid.filter()
        require(grid.slice==[trigger] && grid.focusIndex==0,"preview search selects only the launch probe")
        try capture("result")
        guard let key=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",
            isARepeat:false,keyCode:36) else {require(false,"failed to create Return key event");return}
        let start=ProcessInfo.processInfo.systemUptime
        require(grid.handle(key) && preview.appLaunch.running,"Return starts the launch transition for the preview probe")
        probe.verify(preview,after:start,require)
        // Preserve the verified receipt for export and leave the probe ready for the click test.
        try fm.moveItem(at:probe.receipt,to:work.appendingPathComponent("receipt.txt"))
        try fm.removeItem(at:storeFile)
        try fm.removeItem(at:backup)
    } catch {
        print("Preview check error",error.localizedDescription)
        require(false,"preview import, screenshot and launch verification")
    }
}
#endif
