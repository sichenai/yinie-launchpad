import AppKit
#if PERSONAL
var lastTestTrashURL:URL?
#endif
func checkManagement(_ seed:Layout,_ lib:Library,_ g:Grid,_ require:(Bool,String)->Void) {
    func item(_ t:Tile,_ text:String) -> NSMenuItem? {g.contextMenu(for:t).item(withTitle:text)}
    let first=seed.tiles[0],second=seed.tiles[1]
    require(item(first,"卸载 App…")==nil && item(second,"卸载 App…")==nil,"system and Safari protected")
    #if PERSONAL
    var available=0, running=0
    for t in seed.apps {
        do {_ = try lib.uninstallTarget(t.id);available+=1}
        catch UninstallIssue.running {running+=1}
        catch {}
    }
    print("eligible",available,"running",running)
    require(available>0,"installed App eligibility, read only")
    #else
    require(seed.apps.allSatisfy { tile in
        g.contextMenu(for:tile).items.allSatisfy { item in
            !item.title.contains("卸载") && (item.representedObject as? [String])?.last != "uninstall"
        }
    },"preview provides no uninstall action or explanation for any app")
    #endif
    let hide=item(first,"隐藏 App")!
    g.context(hide)
    require(!g.tiles.contains(first) && lib.matches(first.title).isEmpty && lib.urls[first.id] != nil,"hide excludes grid and search only")
    let newLibrary=Library(try! Layout.read(storeFile))
    require(newLibrary.layout.visibleTiles.count==seed.tiles.count-1 && newLibrary.layout.hiddenApps.map(\.id)==[first.id],"hidden after rescan and reload")
    session.configureMenu()
    let menu=session.menu.items.compactMap{$0.submenu}.first!
    session.restoreApp(menu.items.first!)
    require(lib.layout==seed,"restore menu returns exact order")
    let folder=seed.tiles[14],kids=folder.contents!
    g.showFolder(folder.id)
    g.context(item(kids[0],"隐藏 App")!)
    require(g.tiles==[kids[1]] && lib.layout.visibleTiles[14].contents==[kids[1]],"hide inside folder including preview")
    g.context(item(kids[1],"隐藏 App")!)
    require(g.folder==nil && !g.tiles.contains(where:{$0.id==folder.id}),"last hidden closes and hides folder")
    session.restoreAll()
    require(lib.layout==seed && g.tiles[14]==folder,"restore folder and order")
    g.search.stringValue=kids[0].title;g.filter()
    g.context(item(kids[0],"隐藏 App")!)
    require(g.slice.isEmpty && g.results != nil,"active search refresh")
    g.undoEdit();require(lib.layout==seed,"undo hide")
    #if PERSONAL
    let fm=FileManager.default
    let root=storeDir.appendingPathComponent("Fixtures")
    let uuid=UUID().uuidString
    let file=root.appendingPathComponent("PinchGrid-Test-"+uuid+".app")
    let id="local.pinchgrid.fixture."+uuid
    let fixture=Tile(id:id,title:"测试应用")
    let bin=file.appendingPathComponent("Contents/MacOS/Dummy")
    let plist=file.appendingPathComponent("Contents/Info.plist")
    let marker=root.appendingPathComponent("user-data-"+uuid+".txt")
    try! fm.createDirectory(at:bin.deletingLastPathComponent(),withIntermediateDirectories:true)
    try! Data("test".utf8).write(to:marker)
    try! Data("#!/bin/sh\nexit 0\n".utf8).write(to:bin)
    try! fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:bin.path)
    func writeBundle(_ identifier:String) {
        let info=["CFBundleIdentifier":identifier,"CFBundlePackageType":"APPL","CFBundleExecutable":"Dummy","CFBundleName":fixture.title]
        try! PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:plist,options:.atomic)
    }
    writeBundle(id)
    lib.urls[id]=file;lib.layout.tiles.append(.folder("临时测试",[fixture]));lib.remember()
    let parent=lib.layout.tiles.last!.id
    guard let target=try? lib.uninstallTarget(id) else {
        require(false,"cannot validate temporary fixture path")
        return
    }
    let uninstall=item(fixture,"卸载 App…")!
    let alert=g.uninstallAlert(target)
    require(alert.buttons[0].title=="取消" && alert.buttons[0].keyEquivalent=="\r" && alert.buttons[1].hasDestructiveAction && alert.informativeText.contains(file.path),"cancel default and explicit path")
    let cancel=Timer(timeInterval:0.22,repeats:false) { _ in NSApp.stopModal(withCode:.alertFirstButtonReturn) }
    RunLoop.main.add(cancel,forMode:.modalPanel)
    g.context(uninstall)
    require(fm.fileExists(atPath:file.path) && lib.layout.group(parent) != nil,"cancel kept file and layout")
    writeBundle(id+".changed")
    do {try lib.moveConfirmedAppToTrash(target);require(false,"replaced bundle rejected")}
    catch {require(fm.fileExists(atPath:file.path) && lib.urls[id] != nil,"replaced bundle rejected")}
    writeBundle(id)
    let link=root.appendingPathComponent("Link-"+uuid+".app")
    try! fm.createSymbolicLink(at:link,withDestinationURL:file)
    lib.urls[id]=link
    require((try? lib.uninstallTarget(id))==nil,"symlinks rejected")
    lib.urls[id]=file
    g.showFolder(parent)
    do {
        let confirm=Timer(timeInterval:0.22,repeats:false) { _ in
            NSApp.stopModal(withCode:.alertSecondButtonReturn)
        }
        RunLoop.main.add(confirm,forMode:.modalPanel)
        g.context(uninstall)
        let fileInTrash=lastTestTrashURL
        require(!fm.fileExists(atPath:file.path) && fm.fileExists(atPath:marker.path),"temporary bundle trashed; adjacent data kept")
        require(g.folder==nil && lib.urls[id]==nil && lib.layout==seed && (try? Layout.read(storeFile))==seed,"trash updates folder, icon and persisted layout")
        require(!lib.history.contains(where:{$0.apps.contains(fixture)}),"undo does not revive uninstalled app")
        if let trashed=fileInTrash {
            do {try fm.moveItem(at:trashed,to:file);print("PASS test fixture returned from Trash")}
            catch {print("test fixture remains in Trash",error.localizedDescription)}
        }
    }
    g.reset()
    if !CommandLine.arguments.contains("--skip-focus") {require(g.window?.firstResponder is NSTextView,"search after confirmation")}
    #endif
}
