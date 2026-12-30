import AppKit

func checkFolderCache(_ session:Session,_ require:@escaping(Bool,String)->Void) {
    let g=session.grid!, lib=g.lib
    lib.scan()
    let first=lib.visibleTiles.first(where:{$0.isGroup})!
    let key=g.folderPage(first,0)
    let start=CACurrentMediaTime()
    require(!g.folders.isReady(key),"prewarm starts with empty page cache")
    g.folders.prepare(in:g)
    while !g.folders.isReady(key) && CACurrentMediaTime()-start<4 {
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
    }
    print("Prewarm ms",Int((CACurrentMediaTime()-start)*1000))
    require(g.folders.isReady(key),"large folder prewarmed without opening")
    require(key.cells.allSatisfy{lib.icons[$0.id] != nil || $0.id=="com.apple.iCal"},"folder icon cache includes apps beyond nine preview icons")
    require(g.folder==nil && g.page==0,"prewarming did not move selection")
    let seed=lib.layout
    lib.layout.setHidden(true,for:key.cells[0].id)
    let altered=g.folderPage(lib.visibleTiles.first(where:{$0.id==key.id})!,0)
    require(!g.folders.isReady(altered) && altered.cells.count==key.cells.count-1,"folder image never reuses hidden content")
    lib.layout=seed
    let image=g.folders.picture(for:key,grid:g)!
    require(image.image.width==Int(key.scale*key.crop.width),"folder cache uses the current display scale")
    if let folder=ProcessInfo.processInfo.environment["PINCHGRID_CHECK_IMAGES"] {
        let file=URL(fileURLWithPath:folder).appendingPathComponent("panel.png")
        try! NSBitmapImageRep(cgImage:image.image).representation(using:.png,properties:[:])!.write(to:file)
    }
    let watcher=ApplicationChanges()
    let url=storeDir.appendingPathComponent("watch-(UUID().uuidString)")
    try! FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
    var events=0
    watcher.start(paths:[url.path]) {events+=1}
    for i in 0..<3 {try! Data().write(to:url.appendingPathComponent(String(i)))}
    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.85))
    require(events==1,"app directory changes trigger a debounced update")
}

func checkFolderTransitions(_ session:Session,_ require:@escaping(Bool,String)->Void) {
    guard CommandLine.arguments.contains("--motion-window") else {return}
    let g=session.grid!, win=session.win!, motion=g.folderMotion
    let first=g.lib.visibleTiles.first(where:{$0.isGroup})!
    let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    func wait(_ seconds:Double){RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds))}
    g.reset();win.orderFrontRegardless();wait(0.08)
    let source=g.point(g.slice.firstIndex(where:{$0.id==first.id})!)
    let expectedCenter=g.convert(source,to:g.superview)
    g.showFolder(first.id)
    require(motion.running && motion.sourceRect.contains(expectedCenter),"folder expands from actual icon")
    require(motion.duration==(reduced ? 0.12:0.28),"open uses intended duration")
    wait(0.09)
    if !reduced {
        let frame=motion.currentPanelFrame!
        require(frame.width>motion.sourceRect.width && frame.width<motion.panelRect.width,"expansion has a visible intermediate frame")
    }
    wait(0.32)
    require(!motion.running && g.layer?.opacity==1 && g.folder==first.id,"live folder replaces animated panel")
    g.closeFolder()
    require(motion.running && motion.duration==(reduced ? 0.12:0.23) && motion.sourceRect.contains(expectedCenter),"close returns to same folder")
    wait(0.085)
    if !reduced {
        let frame=motion.currentPanelFrame!
        require(frame.width<motion.panelRect.width && frame.width>motion.sourceRect.width,"collapse has a visible intermediate frame")
    }
    wait(0.28)
    require(!motion.running && g.folder==nil && g.layer?.opacity==1,"home restored after closing")
    g.showFolder(first.id);wait(0.06);g.back();wait(0.36)
    require(!motion.running && g.folder==nil && g.layer?.opacity==1,"early escape reverses opening cleanly")
    g.showFolder(first.id);wait(0.03);g.reset();wait(0.32)
    require(!motion.running && g.folder==nil && g.layer?.opacity==1,"reset cancels stale callbacks")
    // Invalidate all folder frames and immediately open a still-cold folder.
    g.lib.scan()
    let cold=g.folderPage(first,0)
    require(!g.folders.isReady(cold),"refresh invalidates folder and icons")
    let began=CACurrentMediaTime()
    g.showFolder(first.id)
    print("Cold dispatch ms",Int((CACurrentMediaTime()-began)*1000))
    require(motion.running,"cold open starts before the artwork is ready")
    while !g.folders.isReady(cold) && CACurrentMediaTime()-began<3 {wait(0.005)}
    print("Cold artwork ms",Int((CACurrentMediaTime()-began)*1000))
    require(g.folders.isReady(cold),"cold panel receives complete artwork")
    // Artwork is delivered separately from Core Animation's completion callback.
    // The duration and intermediate frames are checked above.
    let deadline=CACurrentMediaTime()+1
    while motion.running && CACurrentMediaTime()<deadline {wait(0.01)}
    require(g.folder==first.id && !motion.running && g.layer?.opacity==1,"cold panel ready for interaction")
    g.closeFolder(animated:false)
    win.orderOut(nil)
    // All the contents disappear while the user is inside a folder, then return.
    let before=g.lib.urls
    g.showFolder(first.id)
    let children=first.contents!
    for t in children {g.lib.urls[t.id]=nil}
    g.reconcileInventory()
    require(g.folder==nil && !g.tiles.contains(where:{$0.id==first.id}),"empty live folder closes when its apps disappear")
    g.lib.urls=before;g.reconcileInventory()
    require(g.tiles.contains(first),"reconnection restores folder including original order")
    let second=g.lib.visibleTiles.first(where:{$0.isGroup && $0.id != first.id})!
    let child=second.contents![0]
    g.search.stringValue=child.title;g.filter()
    g.lib.urls[child.id]=nil;g.reconcileInventory()
    require(g.results?.contains(where:{$0.id==child.id})==false,"open search drops a removed app")
    g.lib.urls=before;g.reconcileInventory()
    require(g.results?.contains(where:{$0.id==child.id})==true,"open search reflects reinstall")
    g.reset()
}
