#if PREVIEW
import AppKit

func checkPreview(_ require:(Bool,String)->Void) {
    guard let probe=LaunchProbe(require) else {return}
    let fm=FileManager.default,work=URL(fileURLWithPath:FileManager.default.currentDirectoryPath)
    let backup=storeDir.appendingPathComponent("before-import.json")
    require(!fm.fileExists(atPath:storeFile.path) && !fm.fileExists(atPath:backup.path),"clean preview test profile")
    let lib=Library(nil)
    require(lib.layout.valid() && lib.urls[Edition.previewID]==nil && lib.urls[Edition.personalID]==nil,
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
        // These are the same Grid, Session and buttons used on a real first launch.
        // The offscreen path renders all three states without opening the trackpad.
        let defaults = UserDefaults.standard
        preview.offerPinchIfNeeded(hadLayout: true)
        require(grid.guide == nil, "existing layout without new preferences skips onboarding")
        for key in ["enablePinch", "instantGesture"] {
            for value in [false, true] {
                defaults.set(value, forKey: key)
                preview.offerPinchIfNeeded(hadLayout: false)
                require(grid.guide == nil && defaults.bool(forKey: key) == value,
                        "keep saved \(key) = \(value) even if layout is missing")
            }
            defaults.removeObject(forKey: key)
        }
        let original = grid.frameAt(0)
        preview.offerPinchIfNeeded(hadLayout: false)
        guard let guide = grid.guide else {require(false,"missing first-launch choice");return}
        require(guide.step == .offer && !grid.modal && !preview.gesture &&
                guide.primary.title == "开启捏合" && guide.secondary.title == "稍后",
                "first launch offers a nonmodal choice with gestures off")
        try capture("first-run")
        require(grid.frameAt(0) != original, "first launch reserves room for the guide")
        for (w,h,top) in [(1280,720,0),(1512,982,32),(512,650,0),(1420,895,0)] {
            window.setContentSize(NSSize(width:w,height:h))
            grid.notch=CGFloat(top)
            grid.positionSearch()
            window.contentView?.layoutSubtreeIfNeeded()
            let center = guide.primary.convert(NSPoint(x:guide.primary.bounds.midX,y:guide.primary.bounds.midY),to:window.contentView)
            let target = window.contentView?.hitTest(center)
            require(guide.frame.minY > grid.gear.maxY && guide.frame.maxY < grid.frameAt(0).minY &&
                    grid.bounds.contains(guide.frame) && grid.hit(grid.point(0)) == 0 &&
                    grid.hit(grid.point(grid.slice.count-1)) == grid.slice.count-1,
                    "guide clears search, settings and hit targets at \(w) × \(h)")
            require(target === guide.primary && guide.bounds.contains(guide.secondary.frame),
                    "visible and clickable controls at \(w) × \(h)")
        }
        grid.notice("临时提示")
        grid.search.stringValue=trigger.title;grid.filter()
        require(grid.focusIndex==0 && grid.slice==[trigger] && grid.guide === guide,
                "search and transient notices remain independent of first use")
        grid.back()
        grid.folder="example";grid.positionSearch()
        require(guide.isHidden,"guide hidden in a folder")
        grid.reset()
        require(!guide.isHidden && grid.guide === guide,"grid reset keeps the choice")
        guide.present(.unavailable)
        try capture("retry")
        require(guide.primary.title=="重新连接" && guide.secondary.title=="稍后","failed connection offers retry and deferral")
        guide.secondary.performClick(nil)
        require(!preview.gesture && grid.guide == nil && grid.frameAt(0)==original &&
                grid.hit(grid.point(0))==0, "Later restores the normal grid without enabling gestures")
        grid.reset()
        preview.offerPinchIfNeeded(hadLayout:true)
        require(grid.guide == nil && preview.menu.items.contains{$0.action == #selector(Session.toggleGesture)},
                "Later does not repeat on reopen and the menu remains available")
        preview.offerPinchIfNeeded(hadLayout:false)
        guard let again=grid.guide else {require(false,"missing retry fixture");return}
        again.present(.enabled)
        try capture("enabled")
        require(again.primary.title=="收起试试" && again.secondary.title=="停用手势","try and disable actions after connection")
        again.secondary.performClick(nil)
        require(grid.guide==nil && !preview.gesture && !Touch.shared.active,"stop without changing system preferences")
        defaults.removeObject(forKey:"enablePinch")
        grid.reset()
        if CommandLine.arguments.contains("--motion-window") {
            preview.offerPinchIfNeeded(hadLayout:false)
            let touch=Touch.shared
            window.orderFrontRegardless()
            require(window.isVisible && grid.guide?.step == .offer, "first choice in a visible launcher window")
            touch.testDeviceLimit=0
            grid.guide?.primary.performClick(nil)
            require(grid.guide?.step == .unavailable && !preview.gesture && !touch.connections.observing,
                    "failed first connection stops listening and stays retryable")
            touch.testDeviceLimit=nil
            if (TrackpadChanges.deviceCount ?? 0)>0 {
                grid.guide?.primary.performClick(nil)
                preview.configureMenu()
                require(grid.guide?.step == .enabled && preview.gesture && touch.active &&
                        preview.menu.items.first{$0.action == #selector(Session.toggleGesture)}?.state == .on,
                        "retry connects to the trackpad, updates the saved choice and settings menu")
                grid.guide?.primary.performClick(nil)
                require(grid.guide==nil && preview.gesture && !window.isVisible,"try now dismisses without disabling pinch")
                preview.toggleGesture()
                require(!preview.gesture && !touch.active,"menu can disable gestures after first use")
                window.orderFrontRegardless()
                preview.toggleGesture()
                require(grid.guide?.step == .enabled && preview.gesture && touch.active,
                        "menu can enable pinch later without a blocking dialog")
                grid.guide?.secondary.performClick(nil)
                require(grid.guide==nil && !preview.gesture && !touch.active && window.isVisible,
                        "Stop from the guide disconnects without closing the grid")
            }
            window.orderOut(nil)
            touch.stop()
            defaults.removeObject(forKey:"enablePinch")
            grid.setGuide(nil)
            grid.reset()
        }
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
