import AppKit

// Only create/move our synthetic bundles inside this test process's temporary store.
func checkInventory(_ require:(Bool,String)->Void) {
    let fm=FileManager.default
    let root=storeDir.appendingPathComponent("InventoryApps")
    let trash=storeDir.appendingPathComponent(".Trash")
    let app=root.appendingPathComponent("Fixture.app")
    let removed=trash.appendingPathComponent(app.lastPathComponent)
    let uid="local.pinchgrid.inventory."+UUID().uuidString
    let other=uid+".second"
    let tile=Tile(id:uid,title:"同步测试图标")
    let group=Tile.folder("同步测试分组",[tile])
    let plist=app.appendingPathComponent("Contents/Info.plist")
    let bin=app.appendingPathComponent("Contents/MacOS/Test")

    func writeInfo(_ id:String,_ version:String="1") throws {
        let info=["CFBundleIdentifier":id,"CFBundlePackageType":"APPL","CFBundleVersion":version,
                  "CFBundleDisplayName":tile.title,"CFBundleExecutable":"Test"]
        try PropertyListSerialization.data(fromPropertyList:info,format:.xml,options:0).write(to:plist,options:.atomic)
    }
    func waitFor(_ ready:()->Bool) {
        let limit=Date(timeIntervalSinceNow:5)
        while !ready() && Date()<limit {RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01))}
        require(ready(),"inventory refresh completed")
    }

    do {
        let lib=Library(nil)
        let original=lib.layout
        lib.remember()
        try fm.createDirectory(at:bin.deletingLastPathComponent(),withIntermediateDirectories:true)
        try fm.createDirectory(at:trash,withIntermediateDirectories:true)
        try writeInfo(uid)
        lib.scan()
        require(lib.urls[uid]==nil && lib.layout==original,"ignore incomplete installations")

        try Data("#!/bin/sh\nexit 0\n".utf8).write(to:bin)
        try fm.setAttributes([.posixPermissions:0o755],ofItemAtPath:bin.path)
        var count=0
        lib.scanInBackground{_ in count+=1}
        lib.layout.setHidden(true,for:original.tiles[0].id)
        lib.scanInBackground{_ in count+=1}
        waitFor {count==2}
        var expected=original
        expected.setHidden(true,for:original.tiles[0].id)
        require(lib.layout.tiles.starts(with:expected.tiles) &&
                lib.layout.apps.count==original.apps.count+1 && lib.visibleApps.last?.id==uid,
                "new app appended once after overlapping scans")
        require(lib.visibleHiddenApps.contains(where:{$0.id==original.tiles[0].id}) &&
                lib.history.last?.apps.contains(where:{$0.id==uid})==true,
                "concurrent hide survives installation and undo keeps newly discovered app")
        let revision=lib.iconRevision
        try writeInfo(uid,"2")
        lib.scanInBackground{_ in count+=1}
        waitFor {count==3}
        require(lib.iconRevision>revision && lib.layout.apps.count==original.apps.count+1,"updated bundle invalidates icon at same path")

        // Store the synthetic bundle inside a folder to exercise the empty-folder case.
        var stored=original
        stored.tiles.insert(group,at:1)
        lib.layout=stored
        lib.scan()
        require(lib.visibleContents(of:group.id)==[tile] && lib.matches(tile.title)==[tile],"fixture visible in group and search")
        try fm.moveItem(at:app,to:removed)
        try fm.createSymbolicLink(at:app,withDestinationURL:removed)
        lib.scanInBackground{_ in count+=1}
        waitFor {count==4}
        require(lib.urls[uid]==nil && lib.visibleContents(of:group.id).isEmpty &&
                lib.visibleTiles==original.tiles && lib.matches(tile.title).isEmpty,
                "missing app and empty folder collapse, including links to Trash")
        require(lib.layout==stored && lib.layout.hiddenApps.isEmpty,"missing app preserves position without becoming manually hidden")
        lib.layout.move(uid,to:nil,before:original.tiles[0].id)
        require(lib.layout.tiles.first?.id==uid && lib.visibleTiles==original.tiles,
                "missing home-screen item leaves no placeholder")
        var partial=stored
        partial.move(original.tiles[0].id,to:group.id)
        lib.layout=partial
        require(lib.visibleContents(of:group.id)==[original.tiles[0]] &&
                lib.visibleTiles.first?.contents==[original.tiles[0]],"folder preview and open folder compact identically")
        lib.layout=stored
        try fm.removeItem(at:app) // Our fixture symlink, not the original bundle.
        try fm.moveItem(at:removed,to:app)
        lib.scan()
        require(lib.visibleTiles==stored.tiles && lib.visibleApps.filter{$0.id==uid}.count==1,"reinstalled item returns inside original folder once")
        lib.layout.setHidden(true,for:uid)
        try fm.moveItem(at:app,to:removed)
        lib.scan()
        require(lib.visibleHiddenApps.isEmpty && lib.layout.hiddenApps.count==1,"offline app kept separate from restorable hidden apps")
        try fm.moveItem(at:removed,to:app)
        lib.scan()
        require(lib.visibleHiddenApps.map(\.id)==[uid] && lib.matches(tile.title).isEmpty,"manual hide persists across reinstall")
        try writeInfo(other)
        lib.scan()
        require(lib.urls[uid]==nil && lib.urls[other]?.path==app.path &&
                lib.visibleApps.last?.id==other,"replacement at same path has fresh identity")
        try fm.moveItem(at:app,to:removed)
    } catch {
        print("Inventory fixture error",error.localizedDescription)
        require(false,"file-based inventory checks")
    }
}
