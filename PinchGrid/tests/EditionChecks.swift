import AppKit

func checkEdition(_ require:(Bool,String)->Void) {
    require(Bundle.main.executableURL?.lastPathComponent==Edition.name &&
            Bundle.main.object(forInfoDictionaryKey:"CFBundleName") as? String == Edition.name,
            "executable, bundle and display names agree")
    require(Bundle.main.bundleIdentifier?.hasPrefix(Edition.identifier+".tests.")==true,
            "app identity matches the build flag and preferences are isolated")
    let folder=storeDir.deletingLastPathComponent().appendingPathComponent("Startup")
    let app=folder.appendingPathComponent("Test.app")
    let volume=URL(fileURLWithPath:"/Volumes/Example/Old.app")
    let saved=Layout(tiles:[Tile(id:"test.saved",title:"已保存")])
    let adjacent=Layout(tiles:[Tile(id:"test.backup",title:"相邻备份")])
    let old=Layout(tiles:[Tile(id:"test.old",title:"旧布局")])
    var reads=0
    func legacy()->Layout? {reads+=1;return old}
    do {
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let empty=Edition.initialLayout(nil,beside:app,legacy:legacy)
        #if PERSONAL
        require(Edition.name=="一捏启动台个人版" && Edition.identifier=="local.pinchgrid.mac" &&
                Edition.directory=="PinchGrid" && Edition.snapshotName=="启动台布局.json","personal identity and layout paths")
        require(empty==old && reads==1,"personal can fall back to legacy layout")
        require(Edition.canRestoreApp(at:volume),"personal may resolve an app on a reconnected volume")
        #else
        require(Edition.name=="一捏启动台" && Edition.identifier=="cc.sichenai.qingqi.preview" &&
                Edition.directory=="QingqiPreview" && Edition.snapshotName=="一捏启动台布局.json","preview identity and layout paths")
        require(empty==nil && reads==0,"preview never requests legacy layout on first launch")
        require(!Edition.canRestoreApp(at:volume),"preview skips external volumes on lookup")
        #endif
        reads=0
        for name in ["启动台布局.json","一捏启动台布局.json"] {
            try adjacent.write(folder.appendingPathComponent(name))
        }
        let seed=Edition.initialLayout(nil,beside:app,legacy:legacy)
        #if PERSONAL
        require(seed==adjacent && reads==0,"personal uses the adjacent backup before legacy")
        #else
        require(seed==nil && reads==0,"preview ignores even valid adjacent backups")
        #endif
        require(Edition.initialLayout(saved,beside:app,legacy:legacy)==saved && reads==0,"saved layout always takes priority")
        require(Edition.isLauncher("local.pinchgrid.mac") && Edition.isLauncher("cc.sichenai.qingqi.preview"),
                "both app IDs excluded from launcher inventory")
        let lib=Library(nil)
        let before=lib.layout
        let first=before.tiles[0]
        lib.remember()
        lib.layout.tiles.removeFirst()
        lib.urls[first.id]=nil
        require(lib.undo() && lib.layout==before && lib.urls[first.id] != nil,
                "undo immediately resolves an app missing from the replacement layout")
    } catch {
        require(false,"cannot create isolated startup fixtures")
    }
}

func checkContact(_ session:Session,_ require:(Bool,String)->Void) {
    var destinations=[String]()
    let original=session.openPage
    session.openPage={destinations.append($0.absoluteString);return true}
    defer {session.openPage=original}
    session.configureMenu()
    guard let links=session.menu.item(withTitle:"联系作者 · 斯晨")?.submenu else {
        require(false,"missing contact submenu");return
    }
    require(session.menu.items.first?.title.hasPrefix(Edition.title)==true &&
            session.menu.items.last?.title.hasPrefix("退出"+Edition.name)==true,
            "menu header and quit command use this edition's name")
    require(destinations.isEmpty && links.items.count==4,"contact menu waits for a click")
    links.performActionForItem(at:0)
    links.performActionForItem(at:1)
    require(destinations==["https://note.sichenai.cc/about#contact","https://github.com/sichenai"],
            "contact actions send only fixed author URLs to the browser")
    let board=NSPasteboard.withUniqueName()
    defer {board.releaseGlobally()}
    session.copyContact(to:board)
    require(links.items.last?.action == #selector(Session.copyContactLink) &&
            board.string(forType:.string)==destinations.first,"copy contact URL on an isolated pasteboard")
}
