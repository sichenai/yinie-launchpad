import AppKit
import SQLite3

struct Tile: Codable, Equatable {
    var id: String
    var title: String
    var contents: [Tile]? = nil
    var hidden: Bool? = nil
    var isGroup: Bool { contents != nil }
    static func folder(_ name: String, _ apps: [Tile]) -> Tile {
        Tile(id: "folder-"+UUID().uuidString, title:name, contents:apps)
    }
}
struct Layout: Codable, Equatable {
    var version = 1
    var tiles: [Tile]
    var apps: [Tile] { tiles.flatMap { $0.contents ?? [$0] } }
    // Retain hidden items in the saved order, even when their folder is entirely hidden.
    var visibleTiles:[Tile] { visibleTiles(where: { _ in true }) }
    func visibleTiles(where installed:(Tile)->Bool) -> [Tile] {
        tiles.compactMap { item in
            if let children=item.contents {
                var group=item
                let shown=children.filter{$0.hidden != true && installed($0)}
                if shown.isEmpty {return nil}
                group.contents=shown
                return group
            }
            return item.hidden==true || !installed(item) ? nil : item
        }
    }
    var hiddenApps:[Tile] { apps.filter{$0.hidden==true} }
    mutating func setHidden(_ hidden:Bool, for key:String?) {
        let flag:Bool?=hidden ? true:nil
        for i in tiles.indices {
            if var items=tiles[i].contents {
                for j in items.indices where key==nil || items[j].id==key {items[j].hidden=flag}
                tiles[i].contents=items
            } else if key==nil || tiles[i].id==key {tiles[i].hidden=flag}
        }
    }
    #if PERSONAL
    mutating func removeApp(_ id:String) {
        for i in tiles.indices where tiles[i].isGroup {tiles[i].contents?.removeAll{$0.id==id}}
        tiles.removeAll{ (!$0.isGroup && $0.id==id) || $0.contents?.isEmpty==true }
    }
    #endif
    func group(_ key:String?) -> Tile? { tiles.first { $0.id == key && $0.isGroup } }
    func valid() -> Bool {
        let all = tiles + tiles.flatMap { $0.contents ?? [] }
        return version == 1 && !tiles.isEmpty && all.count <= 10000 &&
            all.allSatisfy { !$0.title.isEmpty && !$0.id.isEmpty && $0.contents?.isEmpty != true } &&
            Set(all.map(\.id)).count == all.count && !apps.contains(where: \.isGroup)
    }
    mutating func move(_ key:String, to destination:String?, before target:String? = nil, combine:Bool = false) {
        guard key != target, key != destination, target == nil || !combine || destination == nil else {return}
        var next = self
        var moving:Tile
        if let i = next.tiles.firstIndex(where:{$0.id==key}) {
            moving = next.tiles.remove(at:i)
        } else if let i = next.tiles.firstIndex(where:{$0.contents?.contains(where:{$0.id==key})==true}),
                  let j = next.tiles[i].contents?.firstIndex(where:{$0.id==key}) {
            moving = next.tiles[i].contents!.remove(at:j)
            if next.tiles[i].contents!.isEmpty && destination != next.tiles[i].id {next.tiles.remove(at:i)}
        } else {return}
        if let dest = destination {
            guard !moving.isGroup, let i = next.tiles.firstIndex(where:{$0.id==dest && $0.isGroup}) else {return}
            var list = next.tiles[i].contents!
            list.insert(moving, at:list.firstIndex(where:{$0.id==target}) ?? list.count)
            next.tiles[i].contents = list
        } else if let i = next.tiles.firstIndex(where:{$0.id==target}) {
            if combine && !moving.isGroup {
                if next.tiles[i].isGroup {next.tiles[i].contents!.append(moving)}
                else {next.tiles[i] = .folder("新建文件夹",[next.tiles[i],moving])}
            } else {next.tiles.insert(moving, at:i)}
        } else {next.tiles.append(moving)}
        if next.valid() {self = next}
    }
    mutating func ungroup(_ key:String) {
        guard let i=tiles.firstIndex(where:{$0.id==key}), let children=tiles[i].contents else {return}
        tiles.replaceSubrange(i...i,with:children)
    }
    func write(_ file:URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted,.sortedKeys]
        try enc.encode(self).write(to:file,options:.atomic)
    }
    static func read(_ file:URL) throws -> Layout {
        let data = try Data(contentsOf:file)
        guard data.count < 8_000_000 else { throw CocoaError(.fileReadTooLarge) }
        let value = try JSONDecoder().decode(Layout.self,from:data)
        guard value.valid() else {throw CocoaError(.fileReadCorruptFile)}
        return value
    }
    // Open the user's original Launchpad DB strictly read-only. Never copy bookmarks or icon blobs.
    static func legacy() -> Layout? {
        let file = Foundation.FileManager.default.temporaryDirectory.deletingLastPathComponent().appendingPathComponent("0/com.apple.dock.launchpad/db/db")
        var db:OpaquePointer?
        defer {sqlite3_close(db)}
        guard sqlite3_open_v2(file.path,&db,SQLITE_OPEN_READONLY,nil) == SQLITE_OK else {return nil}
        var q:OpaquePointer?
        defer {sqlite3_finalize(q)}
        let sql = """
        SELECT i.rowid,i.parent_id,i.type,coalesce(a.title,g.title,''),coalesce(a.bundleid,''),i.uuid
        FROM items i LEFT JOIN apps a ON i.rowid=a.item_id LEFT JOIN groups g ON g.item_id=i.rowid
        ORDER BY i.parent_id,i.ordering,i.rowid
        """
        guard sqlite3_prepare_v2(db,sql,-1,&q,nil)==SQLITE_OK else {return nil}
        struct Row {let n:Int32,kind:Int32,title:String,key:String}
        var rows:[Int32:[Row]]=[:], root:Int32 = 1
        func str(_ n:Int32) -> String { sqlite3_column_text(q,n).map{String(cString:$0)} ?? "" }
        while sqlite3_step(q)==SQLITE_ROW {
            let n=sqlite3_column_int(q,0)
            if str(5)=="ROOTPAGE" {root=n}
            if !str(5).hasPrefix("HOLDINGPAGE") {
                rows[sqlite3_column_int(q,1),default:[]].append(Row(n:n,kind:sqlite3_column_int(q,2),title:str(3),key:str(4)))
            }
        }
        var seen=Set<String>()
        func collect(_ parent:Int32,_ depth:Int)->[Tile] {
            if depth>6 {return []}
            var list=[Tile]()
            for row in rows[parent] ?? [] {
                if row.kind==3 { list += collect(row.n,depth+1) }
                else if row.kind==2 {
                    let kids=collect(row.n,depth+1)
                    if !kids.isEmpty {list.append(.folder(row.title.isEmpty ? "文件夹" : row.title,kids))}
                } else if !row.key.isEmpty && !row.title.isEmpty && seen.insert(row.key).inserted {
                    list.append(Tile(id:row.key,title:row.title))
                }
            }
            return list
        }
        let layout=Layout(tiles:collect(root,0))
        return layout.valid() ? layout : nil
    }
}
#if CHECKS
let storeDir=URL(fileURLWithPath:Foundation.FileManager.default.currentDirectoryPath).appendingPathComponent("test-data")
#else
let storeDir = Foundation.FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent(Edition.directory)
#endif
let storeFile = storeDir.appendingPathComponent("layout.json")

final class Library {
    var urls=[String:URL](), icons=[String:NSImage](), terms=[String:String]()
    var layout:Layout { didSet { changeNumber &+= 1 } }
    var history=[Layout]()
    private(set) var iconRevision=0
    private var changeNumber=0
    private var scanCallbacks=[(Bool)->Void]()
    private var stamps=[String:AppStamp]()

    // Installation status is not a layout edit. Never conflate missing apps with manual hiding.
    var visibleTiles:[Tile] {layout.visibleTiles {urls[$0.id] != nil}}
    var visibleApps:[Tile] {layout.apps.filter(isVisible)}
    var visibleHiddenApps:[Tile] {layout.hiddenApps.filter{urls[$0.id] != nil}}
    func visibleContents(of id:String)->[Tile] {
        layout.group(id)?.contents?.filter(isVisible) ?? []
    }
    private func isVisible(_ app:Tile)->Bool {app.hidden != true && urls[app.id] != nil}

    var writeError:String?
    init(_ seed: Layout?) {
        layout=seed ?? Layout(tiles:[])
        scan()
    }
    static func layoutIdentifier(_ id:String, at url:URL, known:Set<String>) -> String {
        if url.lastPathComponent=="wechatwebdevtools.app" && id=="com.github.Electron" {return "com.tencent.webplusdevtools"}
        if url.lastPathComponent=="WorkBuddy.app" && id=="com.tencent.workbuddy.mac" && known.contains("com.workbuddy.workbuddy") {return "com.workbuddy.workbuddy"}
        return id
    }
    private struct AppStamp:Equatable {
        let inode:UInt64
        let modified:Date
        let version:String?
    }
    private struct Inventory {
        var available=[String:URL]()
        var stamps=[String:AppStamp]()
        var added=[Tile]()
    }
    // A moved bundle can still be registered with Launch Services. Check the actual
    // executable and both the original and resolved path, including Trash on other volumes.
    private static func bundleInfo(_ file:URL) -> (String, [String:Any], AppStamp)? {
        let fm=Foundation.FileManager.default
        guard file.isFileURL, file.pathExtension.lowercased()=="app" else {return nil}
        let real=file.resolvingSymlinksInPath()
        let trash:Set<String> = [".Trash",".Trashes"]
        guard trash.isDisjoint(with:file.pathComponents), trash.isDisjoint(with:real.pathComponents),
              let attrs=try? fm.attributesOfItem(atPath:real.path),
              attrs[.type] as? FileAttributeType == .typeDirectory,
              let inode=attrs[.systemFileNumber] as? NSNumber,
              let modified=attrs[.modificationDate] as? Date,
              // Bundle(url:) can return the old Info.plist after an in-place replacement.
              let info=CFBundleCopyInfoDictionaryForURL(real as CFURL) as? [String:Any],
              let id=info["CFBundleIdentifier"] as? String, !id.isEmpty,
              let executable=info["CFBundleExecutable"] as? String,
              !executable.isEmpty,!executable.contains("/"),executable != ".",executable != ".."
        else {return nil}
        // Include native apps, wrapped iOS apps and flat bundles.
        guard ["Contents/MacOS/","WrappedBundle/",""].contains(where:{ prefix in
            let path=real.appendingPathComponent(prefix+executable).path
            var isDir:ObjCBool=false
            return fm.fileExists(atPath:path,isDirectory:&isDir) && !isDir.boolValue && fm.isExecutableFile(atPath:path)
        }) else {return nil}
        return (id,info,AppStamp(inode:inode.uint64Value,modified:modified,version:info["CFBundleVersion"] as? String))
    }
    // Enumerate files from a value snapshot. Never pass AppKit objects to a background queue.
    private static func discover(_ layout:Layout) -> Inventory {
        let fm=Foundation.FileManager.default
        var inventory=Inventory()
        let known=Set(layout.apps.map(\.id))
        func register(_ file:URL) {
            guard let (identifier,info,stamp)=bundleInfo(file), !Edition.isLauncher(identifier) else {return}
            let id=layoutIdentifier(identifier,at:file,known:known)
            guard inventory.available[id]==nil else {return}
            inventory.available[id]=file
            inventory.stamps[id]=stamp
            guard !known.contains(id),info["LSBackgroundOnly"] as? Bool != true,
                  info["LSUIElement"] as? Bool != true,
                  !["com.apple.news","com.apple.launchpad","com.apple.bootcampassistant","com.apple.Apps","com.apple.GenerativePlaygroundApp"].contains(id) else {return}
            let bundle=Bundle(url:file)
            let localized=bundle?.bundleIdentifier==identifier ? bundle?.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String : nil
            let title=localized ?? info["CFBundleDisplayName"] as? String ?? (fm.displayName(atPath:file.path) as NSString).deletingPathExtension
            if !title.isEmpty {inventory.added.append(Tile(id:id,title:title))}
        }
        func visit(_ root:URL, _ depth:Int) {
            guard depth<4,let files = try? fm.contentsOfDirectory(at:root,includingPropertiesForKeys:[.isDirectoryKey,.isPackageKey,.isSymbolicLinkKey],options:.skipsHiddenFiles) else {return}
            for file in files {
                guard file.pathExtension.lowercased()=="app" else {
                    if let r=try? file.resourceValues(forKeys:[.isDirectoryKey,.isPackageKey,.isSymbolicLinkKey]),
                       r.isDirectory==true,r.isSymbolicLink != true,r.isPackage != true {visit(file,depth+1)}
                    continue
                }
                register(file)
            }
        }
        for path in ["/Applications",fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,"/System/Applications"] {
            visit(URL(fileURLWithPath:path),0)
        }
        #if CHECKS
        visit(storeDir.appendingPathComponent("InventoryApps"),0)
        #endif
        // Safari may be a hidden link into the system cryptex, omitted by directory listings.
        if inventory.available["com.apple.Safari"]==nil {
            register(URL(fileURLWithPath:"/Applications/Safari.app"))
        }
        // A saved app may live outside Applications (for example on a reconnected drive).
        // Never crawl other volumes or add unrelated apps from Launch Services.
        for id in known where inventory.available[id]==nil {
            guard !Edition.isLauncher(id),let file=NSWorkspace.shared.urlForApplication(withBundleIdentifier:id),
                  Edition.canRestoreApp(at:file),
                  let (found,_,stamp)=bundleInfo(file), found==id else {continue}
            inventory.available[id]=file
            inventory.stamps[id]=stamp
        }
        inventory.added.sort{$0.title.localizedStandardCompare($1.title) == .orderedAscending}
        return inventory
    }
    @discardableResult private func applyInventory(_ inventory:Inventory,force:Bool)->Bool {
        guard force || inventory.available != urls || inventory.stamps != stamps || !inventory.added.isEmpty else {return false}
        if force {icons.removeAll()}
        else {
            icons=icons.filter { key,_ in
                urls[key]==inventory.available[key] && stamps[key]==inventory.stamps[key]
            }
        }
        urls=inventory.available
        stamps=inventory.stamps
        iconRevision &+= 1
        terms.removeAll()
        if !inventory.added.isEmpty {
            layout.tiles += inventory.added
            // Undo is for user edits; discovering a new application should survive it.
            for i in history.indices {
                let remembered=Set(history[i].apps.map(\.id))
                history[i].tiles += inventory.added.filter{!remembered.contains($0.id)}
            }
        }
        return true
    }
    func scan() {
        changeNumber &+= 1
        applyInventory(Self.discover(layout),force:true)
    }
    func scanInBackground(_ completed:@escaping (Bool)->Void) {
        scanCallbacks.append(completed)
        if scanCallbacks.count==1 {startScan()}
    }
    private func startScan() {
        let start=changeNumber, source=layout, requested=scanCallbacks.count
        DispatchQueue.global(qos:.utility).async { [weak self] in
            let inventory=Library.discover(source)
            DispatchQueue.main.async { [weak self] in
                guard let self=self else {return}
                // Coalesce overlapping events. A newer notification, import, uninstall
                // or edit must not be overwritten by a stale result or dropped.
                guard start==self.changeNumber, requested==self.scanCallbacks.count else {
                    self.startScan()
                    return
                }
                let callbacks=self.scanCallbacks
                self.scanCallbacks.removeAll()
                let changed=self.applyInventory(inventory,force:false)
                if !inventory.added.isEmpty {self.save()}
                for callback in callbacks {callback(changed)}
            }
        }
    }
    func icon(_ item:Tile)->NSImage {
        if let pic=icons[item.id] {return pic}
        guard let file=urls[item.id] else {return NSImage(systemSymbolName:"questionmark.app",accessibilityDescription:nil)!}
        let pic=NSWorkspace.shared.icon(forFile:file.resolvingSymlinksInPath().path)
        pic.size=NSSize(width:128,height:128)
        icons[item.id]=pic
        return pic
    }
    func matches(_ query:String) -> [Tile] {
        let q=query.lowercased().replacingOccurrences(of:" ",with:"")
        return visibleApps.filter { t in
            if terms[t.id]==nil {
                let roman=t.title.applyingTransform(.toLatin,reverse:false)?.folding(options:.diacriticInsensitive,locale:.current) ?? ""
                let initials=String(roman.split(separator:" ").compactMap{$0.first})
                let filename=urls[t.id]?.deletingPathExtension().lastPathComponent ?? ""
                terms[t.id]=[t.title,filename,roman,initials].joined(separator:"|").lowercased().replacingOccurrences(of:" ",with:"")
            }
            return terms[t.id]!.contains(q)
        }
    }
    func remember() {
        history.append(layout)
        if history.count>30 {history.removeFirst()}
    }
    func undo() -> Bool {
        guard let previous=history.popLast() else {return false}
        let current=Set(layout.apps.map(\.id))
        layout=previous
        // A previous layout can have IDs outside the imported inventory.
        // Resolve them again immediately, without rescanning for ordinary moves.
        if previous.apps.contains(where:{!current.contains($0.id)}) {scan()}
        return true
    }
    // Resolve the imported layout once. Keep the live layout and undo history
    // intact if either the backup or the atomic replacement fails.
    func replaceFromImport(_ input:Layout) throws {
        guard input.valid() else {throw CocoaError(.fileReadCorruptFile)}
        var inventory=Self.discover(input)
        var candidate=input
        candidate.tiles += inventory.added
        guard candidate.valid() else {throw CocoaError(.fileReadCorruptFile)}
        try FileManager.default.createDirectory(at:storeDir,withIntermediateDirectories:true)
        try layout.write(storeDir.appendingPathComponent("before-import.json"))
        try candidate.write(storeFile)
        remember()
        layout=candidate
        inventory.added.removeAll() // New apps are already in candidate, not in the previous layout.
        applyInventory(inventory,force:true)
        writeError=nil
    }
    func save() {
        do {
            try Foundation.FileManager.default.createDirectory(at:storeDir,withIntermediateDirectories:true)
            try layout.write(storeFile)
            writeError=nil
        } catch {writeError=error.localizedDescription}
    }
}
