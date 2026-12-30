import AppKit

// Use real bundle IDs for resolution, but no saved user layout or app names.
private func sampleLayout() -> Layout {
    let installed = Library(nil)
    let ids = installed.layout.apps.map(\.id)
    let safari = "com.apple.Safari"
    guard let system = ids.first(where: { installed.urls[$0]?.path.hasPrefix("/System/") == true && $0 != safari }),
          installed.urls[safari] != nil else {
        print("FAIL system app or Safari unavailable"); exit(1)
    }
    let ordered = [system, safari] + ids.filter { $0 != system && $0 != safari }
    var apps = ordered.enumerated().map { Tile(id: $1, title: String(format: "样例%04d", $0)) }
    guard apps.count >= 43 else { print("FAIL need 43 apps for the folder and paging checks"); exit(1) }
    apps[13].title = "一捏演示工具"
    apps[14].title = "测试时钟"
    var tiles = Array(apps.prefix(13))
    tiles.append(.folder("示例工具", Array(apps[13..<41])))
    tiles.append(.folder("示例分组", Array(apps[41..<43])))
    tiles.append(contentsOf: apps.dropFirst(43))
    return Layout(tiles: tiles)
}

func runChecks(_ screen:NSScreen) {
    _=FileManager.default.changeCurrentDirectoryPath(Bundle.main.bundleURL.deletingLastPathComponent().path)
    func require(_ value:Bool,_ name:String){
        print(value ? "PASS" : "FAIL",name)
        if !value {exit(1)}
    }
    require(storeDir.deletingLastPathComponent().standardizedFileURL.path == Bundle.main.bundleURL.deletingLastPathComponent().standardizedFileURL.path, "isolated test storage")
    checkEdition(require)
    #if PREVIEW
    checkPreview(require)
    #endif
    // Optionally verify an old export in memory, without using it for UI tests.
    if let path = ProcessInfo.processInfo.environment["PINCHGRID_REFERENCE_LAYOUT"] {
        guard let old = try? Layout.read(URL(fileURLWithPath: path)) else {
            print("FAIL cannot read reference layout"); exit(1)
        }
        let imported = Library(old)
        let missing = Set(old.apps.filter { imported.urls[$0.id] == nil }.map(\.id))
        let once = imported.layout
        require(once.tiles.starts(with: old.tiles), "preserve original order and folder contents")
        require(once.valid(), "no duplicate identifiers after import")
        imported.scan()
        require(imported.layout == once, "a second scan adds no duplicates")
        print("reference", old.tiles.count, "tiles,", old.apps.count, "apps, now", once.apps.count, "unresolved", missing.count)
        let ids=Set(imported.visibleTiles.flatMap{$0.contents ?? [$0]}.map(\.id))
        require(ids.isDisjoint(with:missing) && ids==Set(imported.visibleApps.map(\.id)),
                "missing apps excluded from grid and folder previews")
        require(old.apps.filter{missing.contains($0.id)}.allSatisfy{ app in
            !imported.matches(app.title).contains(where:{$0.id==app.id})
        }, "missing apps excluded from search")
        if let expected=ProcessInfo.processInfo.environment["PINCHGRID_EXPECT_MISSING"] {
            require(missing==Set(expected.split(separator:",").map(String.init)), "missing identifiers match supplied expectation")
        }
    }
    checkInventory(require)
    let seed = sampleLayout()
    let lib=Library(seed);session.lib=lib
    require(seed.apps.allSatisfy{lib.urls[$0.id] != nil},"resolve installed apps")
    require(seed.valid() && lib.layout==seed,"no duplicates")
    require(lib.matches("ynysgj").contains(where:{$0.title=="一捏演示工具"}),"pinyin")
    require(lib.matches("测试时钟").count==1,"query folder")
    require(lib.matches("nothing.bad").isEmpty,"empty search")
    var model=seed
    let a=model.tiles[0],b=model.tiles[1]
    model.move(b.id,to:nil,before:a.id)
    require(model.tiles.first==b,"reorder")
    model.move(b.id,to:nil,before:a.id,combine:true)
    require(model.tiles.first?.contents==[a,b],"merge")
    let group=model.tiles.first!.id
    model.move(b.id,to:nil);require(model.tiles.last==b,"move out")
    model.move(b.id,to:group,before:a.id);require(model.group(group)?.contents==[b,a],"move in")
    model.ungroup(group);require(model.tiles.first==b && model.apps.count==seed.apps.count,"ungroup")
    var pinch=Pinch()
    func simulate(_ size:Double,_ time:Double,_ dx:Double=0,_ count:Int=4)->Int {
        var points=[Int32:CGPoint]()
        for i in 0..<count {points[Int32(i)]=CGPoint(x:0.5+dx+(i%2==0 ? -size:size),y:0.5+(i<2 ? -size:size))}
        return pinch.update(points,time:time)
    }
    require(simulate(0.16,0)==0 && simulate(0.16,0.06,0.19)==0,"no trigger on swipe")
    require(simulate(0.09,0.12)==1 && simulate(0.2,0.18)==0,"single pinch")
    require(simulate(0,0.21,0,0)==0 && simulate(0.07,0.24)==0 && simulate(0.19,0.33)==(-1),"spread")
    require(simulate(0.2,0.8,0,3)==0 && simulate(0.03,0.92,0,3)==0,"ignore three fingers")
    checkPaging(require)
    checkPageLayers(lib,require)
    checkPagingPerformance(lib,require)
    checkTrackpadChanges(require)
    session.setup(screen);let g=session.grid!
    checkContact(session,require)
    print("desktop image available",g.wallpaper != nil)
    let win=session.win!
    win.setFrame(NSRect(x:0,y:0,width:2560,height:1415),display:false);g.reset()
    func capture(_ name:String) {
        g.layoutSubtreeIfNeeded();g.displayIfNeeded()
        guard let bitmap=win.contentView!.bitmapImageRepForCachingDisplay(in:g.bounds) else {exit(2)}
        win.contentView!.cacheDisplay(in:g.bounds,to:bitmap)
        try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:name+".png"))
    }
    capture("main")
    let last = min(35,seed.tiles.count) - 1
    require(g.slice == Array(seed.tiles.prefix(35)) && g.hit(g.point(last)) == last,"grid")
    func click(_ index:Int) {
        let point=g.convert(g.point(index),to:nil)
        for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
            let e=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:win.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
            if type == .leftMouseDown {g.mouseDown(with:e)} else {g.mouseUp(with:e)}
        }
    }
    click(13);require(g.folder==seed.tiles[13].id && g.slice.count==28,"folder click")
    capture("folder")
    g.back();require(g.folder==nil,"back")
    win.setFrame(NSRect(x:0,y:0,width:1440,height:900),display:false);g.reset();capture("compact")
    g.search.stringValue="ynys";g.filter();capture("search")
    require(g.slice.count>0 && g.focusIndex==0,"search selection")
    g.back();require(g.results==nil,"reset search")
    lib.layout.tiles=seed.apps;g.turn(1);require(g.page==1 && g.slice.first==seed.apps[35],"second page")
    let lastPage = (seed.apps.count - 1) / 35
    g.turn(lastPage)
    require(g.page == lastPage && g.slice == Array(seed.apps.dropFirst(lastPage * 35)),"last page")
    lib.layout=seed
    g.reset()
    let p1=g.convert(g.point(0),to:nil), p2=g.convert(g.point(1),to:nil)
    for (type,pt) in [(NSEvent.EventType.leftMouseDown,p1),(.leftMouseDragged,p2),(.leftMouseUp,p2)] {
        let e=NSEvent.mouseEvent(with:type,location:pt,modifierFlags:[],timestamp:1,windowNumber:win.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        switch type {
        case .leftMouseDown:g.mouseDown(with:e)
        case .leftMouseDragged:g.mouseDragged(with:e)
        default:g.mouseUp(with:e)
        }
    }
    require(lib.layout.tiles.first?.contents==[b,a],"drag to create")
    let newLibrary=Library(try! Layout.read(storeFile))
    require(newLibrary.layout==lib.layout,"layout reload")
    g.undoEdit()
    require((try? Layout.read(storeFile))==seed,"undo and persist")
    checkSpeed(lib,g,require)
    checkFolderCache(session,require)
    // Snapshot comparisons above cover the bitmap fallback. Window tests
    // below use the same live layer hierarchy as the shipping application.
    g.enablePaging()
    require(g.pager?.isHidden==false,"window checks use interactive paging")
    let reboundFrames=checkMotion(session,require)
    checkLivePaging(session,require)
    checkFolderTransitions(session,require)
    checkAppLaunchMotion(session,require)
    checkRealOpen(session,require)
    if CommandLine.arguments.contains("--skip-focus") {
        checkManagement(seed,lib,g,require)
        print("SKIP live keyboard focus, window dismissal and reopening")
        print("DONE");exit(0)
    }
    // Return from applicationDidFinishLaunching before checking keyboard focus.
    DispatchQueue.main.async {
        if reboundFrames.isEmpty {session.show()}
        else {
            session.lastScan = .distantPast
            for frame in reboundFrames {session.handleGesture(3,frame,0)}
        }
    }
    DispatchQueue.main.asyncAfter(deadline:.now()+0.55) {
        print("first", NSApp.isActive,win.isKeyWindow,win.isVisible);require(win.isVisible && win.isKeyWindow,"live window")
        require(win.firstResponder is NSTextView,"search field active")
        if !reboundFrames.isEmpty {
            require(!session.motion.busy && !win.ignoresMouseEvents && win.firstResponder===g.search.currentEditor(),
                    "search accepts keyboard input after the first quick rebound")
        }
        checkManagement(seed,lib,g,require)
        session.hide()
        require(!win.isVisible,"dismiss")
        DispatchQueue.main.asyncAfter(deadline:.now()+0.16) {
            session.show()
            DispatchQueue.main.asyncAfter(deadline:.now()+0.52) {
                print("again", NSApp.isActive,win.isKeyWindow,win.isVisible);require(win.isVisible && win.isKeyWindow,"reopen")
                session.hide()
                print("DONE");exit(0)
            }
        }
    }
}
