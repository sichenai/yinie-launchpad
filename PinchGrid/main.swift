import AppKit
import Carbon
import CoreImage
import UniformTypeIdentifiers

func blurred(_ screen:NSScreen) -> NSImage? {
    guard let url=NSWorkspace.shared.desktopImageURL(for:screen),url.isFileURL,
          let src=CGImageSourceCreateWithURL(url as CFURL,nil),
          let small=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:960] as CFDictionary) else {return nil}
    let image=CIImage(cgImage:small)
    let filter=image.clampedToExtent().applyingFilter("CIGaussianBlur",parameters:[kCIInputRadiusKey:17]).cropped(to:image.extent)
    guard let cg=CIContext().createCGImage(filter,from:image.extent) else {return nil}
    return NSImage(cgImage:cg,size:.zero)
}
#if CHECKS
let testing=CommandLine.arguments.contains("--check")
#endif
final class Session:NSObject,NSApplicationDelegate,NSWindowDelegate {
    var win:LauncherWindow!
    var grid:Grid!
    var motion:LaunchMotion!
    let appLaunch=AppLaunch()
    var followsFingers:Bool {
        get {!UserDefaults.standard.bool(forKey:"instantGesture")}
        set {UserDefaults.standard.set(!newValue,forKey:"instantGesture")}
    }
    var lib:Library!
    var status:NSStatusItem!
    var hotKey:EventHotKeyRef?
    var showingMenu=false
    var gesture:Bool {
        get {UserDefaults.standard.bool(forKey:"enablePinch")}
        set {UserDefaults.standard.set(newValue,forKey:"enablePinch")}
    }
    let menu=NSMenu()
    var lastScreen:NSScreen?
    var priorApp:NSRunningApplication?
    var lastScan=Date()
    let appChanges=ApplicationChanges()
    func applicationDidFinishLaunching(_ notification:Notification) {
        guard let screen=NSScreen.main else {print("No GUI session");exit(2)}
        #if CHECKS
        if testing {runChecks(screen);return}
        #endif
        guard Bundle.main.bundleIdentifier==Edition.identifier else {
            print("应用标识与编译版本不匹配，已停止启动。")
            exit(2)
        }
        // A damaged file still belongs to an existing user. Capture this before lib.save().
        let hadLayout=Foundation.FileManager.default.fileExists(atPath:storeFile.path)
        let existing=try? Layout.read(storeFile)
        lib=Library(Edition.initialLayout(existing))
        if existing==nil && hadLayout {
            let dest=storeDir.appendingPathComponent("layout-recovery-\(UUID().uuidString).json")
            do {try Foundation.FileManager.default.copyItem(at:storeFile,to:dest)}
            catch { NSApp.presentError(error);NSApp.terminate(nil);return }
        }
        lib.save()
        setup(screen)
        status=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        status.button?.image=NSImage(systemSymbolName:"square.grid.3x3.fill",accessibilityDescription:Edition.name)
        status.button?.toolTip=Edition.name+" · 点按打开，右键设置"
        status.button?.target=self;status.button?.action=#selector(statusClick)
        status.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        var spec=EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(),{ _,_,_ in
            DispatchQueue.main.async { session.toggle() };return noErr
        },1,&spec,nil,nil)
        let keyID=EventHotKeyID(signature:0x50475244,id:1)
        let result=RegisterEventHotKey(UInt32(kVK_Space),UInt32(controlKey | optionKey),keyID,GetApplicationEventTarget(),0,&hotKey)
        Touch.shared.action={ [weak self] device,frame,instant in
            self?.handleGesture(device,frame,instant)
        }
        Touch.shared.gestureInProgress={ [weak self] in self?.motion.busy==true }
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(wake),name:NSWorkspace.didWakeNotification,object:nil)
        appChanges.start { [weak self] in self?.rescan() }
        #if PREVIEW
        offerPinchIfNeeded(hadLayout:hadLayout)
        #endif
        grid.enablePaging()
        show()
        #if PERSONAL
        if existing==nil {grid.notice(Edition.firstRun)}
        #endif
        if result != noErr {grid.notice("快捷键被占用，可点菜单栏九宫格打开")}
        if gesture && !Touch.shared.start() {grid.notice("触控板未连接，请在设置中重试")}
        if let err=lib.writeError {grid.notice("保存失败 · "+err)}
    }
    func setup(_ screen:NSScreen) {
        win=LauncherWindow(contentRect:screen.frame,styleMask:.borderless,backing:.buffered,defer:false)
        win.isReleasedWhenClosed=false;win.level = .floating
        win.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle,.stationary]
        win.isOpaque=false;win.backgroundColor = .clear;win.hasShadow=false;win.animationBehavior = .none
        grid=Grid(lib:lib,rect:NSRect(origin:.zero,size:screen.frame.size))
        grid.wantsLayer=true
        grid.launch={ [weak self] item,url in self?.launch(item,at:url) }
        grid.dismiss={ [weak self] in self?.hide() }
        grid.settings={ [weak self] e in self?.showMenu(e) }
        grid.requestScan={ [weak self] in self?.rescan() }
        win.grid=grid
        motion=LaunchMotion(window:win,grid:grid)
        win.delegate=self
        grid.wallpaper=blurred(screen);lastScreen=screen
    }
    @objc func wake(){
        cancelMotion()
        if gesture {_=Touch.shared.start()}
        lastScreen=nil;rescan()
    }
    func applicationDidChangeScreenParameters(_ notification:Notification) {
        lastScreen=nil
        if win?.isVisible==true {hide()}
    }
    func applicationWillTerminate(_ notification:Notification){
        Touch.shared.stop();if let key=hotKey {UnregisterEventHotKey(key)}
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {
        if win != nil && !win.isVisible {show()}
        return true
    }
    @objc func statusClick(){
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control)==true {
            configureMenu();showingMenu=true
            if let b=status.button {menu.popUp(positioning:nil,at:NSPoint(x:0,y:b.bounds.height+2),in:b)}
            showingMenu=false
        } else {toggle()}
    }
    func toggle(){if !appLaunch.running && !grid.modal && !showingMenu {win.isVisible ? hide():show()}}
    func show(){
        appLaunch.cancel()
        motion.reset()
        prepareWindow()
        activateWindow()
    }
    func rescan() {
        guard !grid.dragging,!grid.modal,!showingMenu else {appChanges.schedule();return}
        lastScan=Date()
        lib.scanInBackground { [weak self] changed in
            guard let self=self,changed else {return}
            self.grid.reconcileInventory()
            if self.lib.writeError != nil {self.grid.notice("布局保存失败，请从菜单导出备份")}
        }
    }
    func prepareWindow(){
        if let front=NSWorkspace.shared.frontmostApplication,front.processIdentifier != ProcessInfo.processInfo.processIdentifier {priorApp=front}
        if Date().timeIntervalSince(lastScan)>2 {rescan()}
        let screen=NSScreen.screens.first(where:{$0.frame.contains(NSEvent.mouseLocation)}) ?? NSScreen.main!
        if win.frame != screen.frame {win.setFrame(screen.frame,display:false)}
        if screen != lastScreen {grid.wallpaper=blurred(screen);lastScreen=screen}
        #if PREVIEW
        // After Esc, a click or a gesture, reopen on the normal grid.
        if grid.guide?.step == .enabled {grid.setGuide(nil)}
        #endif
        grid.notch=screen.safeAreaInsets.top
        grid.reset()
        grid.folders.prepare(in:grid)
    }
    func activateWindow(){
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        win.makeFirstResponder(grid.search)
        DispatchQueue.main.async { [weak self] in
            guard let self=self,self.win.isVisible,!self.win.isKeyWindow,!self.grid.modal,!self.motion.busy,!self.appLaunch.running else {return}
            NSApp.activate(ignoringOtherApps:true)
            self.win.makeKeyAndOrderFront(nil)
        }
    }
    func hide(){
        appLaunch.cancel()
        grid.pager?.stop();grid.folderMotion.cancel();grid.cancelDrag();win.orderOut(nil);motion.reset()
        if NSApp.isActive {
            if let last=priorApp,!last.isTerminated { NSApp.yieldActivation(to:last);_=last.activate(options:[]) }
            else {NSApp.deactivate()}
        }
        priorApp=nil
    }
    func windowDidResignKey(_ notification:Notification) {
        DispatchQueue.main.async { [weak self] in
            guard let self=self,self.win.isVisible,!self.win.isKeyWindow,!self.showingMenu,!self.grid.modal,!self.motion.busy,!self.appLaunch.running else {return}
            self.grid.pager?.stop();self.grid.cancelDrag()
            self.win.orderOut(nil)
        }
    }
    func showMenu(_ e:NSEvent){
        configureMenu();showingMenu=true;NSMenu.popUpContextMenu(menu,with:e,for:grid);showingMenu=false
    }
    func configureMenu(){
        menu.removeAllItems()
        func add(_ title:String,_ selector:Selector)->NSMenuItem {
            let option=menu.addItem(withTitle:title,action:selector,keyEquivalent:"");option.target=self;return option
        }
        let header=menu.addItem(withTitle:Edition.title+(hotKey==nil ? "":"    ⌃⌥ 空格"),action:nil,keyEquivalent:"");header.isEnabled=false
        let check=add(gesture && !Touch.shared.active ? "四指或五指捏合 · 未连接，点按重试":"四指或五指捏合打开，张开收起",#selector(toggleGesture))
        check.state=Touch.shared.active ? .on:.off
        let tracking=add("捏合动画跟随手势",#selector(toggleTracking))
        tracking.state=followsFingers ? .on:.off
        if gesture && !Touch.shared.active {_=add("停用手势",#selector(disableGesture))}
        menu.addItem(.separator())
        _=add("平铺查看全部 App",#selector(browseApps))
        _=add("撤销上次整理    ⌘Z",#selector(undoLayout))
        let hidden=lib.visibleHiddenApps.sorted{$0.title.localizedStandardCompare($1.title) == .orderedAscending}
        let restore=menu.addItem(withTitle:"恢复隐藏的 App（\(hidden.count)）",action:nil,keyEquivalent:"")
        if !hidden.isEmpty {
            let sub=NSMenu()
            for app in hidden {
                let item=sub.addItem(withTitle:app.title,action:#selector(restoreApp(_:)),keyEquivalent:"")
                let icon=lib.icon(app).copy() as! NSImage
                icon.size=NSSize(width:18,height:18);item.image=icon
                item.target=self;item.representedObject=app.id;item.toolTip=lib.urls[app.id]?.path
            }
            if hidden.count>1 {
                sub.addItem(.separator())
                sub.addItem(withTitle:"全部恢复",action:#selector(restoreAll),keyEquivalent:"").target=self
            }
            menu.setSubmenu(sub,for:restore)
        }
        _=add("刷新应用列表",#selector(refresh))
        #if PREVIEW
        _=add("尝试读取本机旧启动台…",#selector(importFromMac))
        #endif
        _=add("导出布局…",#selector(exportLayout))
        _=add("导入布局…",#selector(importLayout))
        menu.addItem(.separator())
        _=add("使用说明",#selector(help))
        let contact=menu.addItem(withTitle:"联系作者 · 斯晨",action:nil,keyEquivalent:"")
        let links=NSMenu(title:contact.title)
        func link(_ title:String,_ icon:String,_ action:Selector,_ url:URL) {
            let item=links.addItem(withTitle:title,action:action,keyEquivalent:"")
            item.target=self
            item.toolTip=url.absoluteString
            item.image=NSImage(systemSymbolName:icon,accessibilityDescription:nil)
        }
        link("QQ 扫码联系（打开网页）","qrcode",#selector(showContact),Self.contactPage)
        link("GitHub · sichenai","arrow.up.right.square",#selector(showProfile),Self.profile)
        links.addItem(.separator())
        link("复制联系页链接","doc.on.doc",#selector(copyContactLink),Self.contactPage)
        menu.setSubmenu(links,for:contact)
        _=add("退出"+Edition.name+"    ⌘Q",#selector(quit))
    }
    // Fixed public destinations. No requests at launch, no layout or device data in URLs.
    static let contactPage=URL(string:"https://note.sichenai.cc/about#contact")!
    static let profile=URL(string:"https://github.com/sichenai")!
    var openPage:(URL)->Bool={NSWorkspace.shared.open($0)}
    private func visit(_ url:URL) {
        if !openPage(url) {message("无法打开网页","请在浏览器中访问\n"+url.absoluteString)}
    }
    @objc func showContact(){visit(Self.contactPage)}
    @objc func showProfile(){visit(Self.profile)}
    @objc func copyContactLink(){copyContact(to:.general)}
    func copyContact(to board:NSPasteboard) {
        board.clearContents()
        let ok=board.setString(Self.contactPage.absoluteString,forType:.string)
        if !ok {message("未能复制","联系页地址为\n"+Self.contactPage.absoluteString)}
        else if win.isVisible {grid.notice("已复制斯晨的联系页链接")}
    }
    @objc func toggleTracking(){cancelMotion();followsFingers.toggle()}
    @objc func disableGesture(){
        cancelMotion();gesture=false;Touch.shared.stop()
        #if PREVIEW
        if grid.guide != nil {
            grid.setGuide(nil)
            grid.notice("手势已停用，可点菜单栏九宫格打开")
        }
        #endif
    }
    func startGesture() -> Bool {
        guard Touch.shared.start() else {
            if !gesture {Touch.shared.stop()}
            return false
        }
        gesture=true
        return true
    }
    @objc func toggleGesture(){
        if Touch.shared.active {disableGesture();return}
        #if PREVIEW
        if !gesture && win.isVisible && grid.folder==nil {
            if grid.guide==nil {grid.setGuide(GestureGuide(session:self))}
            enableFromGuide()
            return
        }
        if grid.guide != nil {grid.setGuide(nil)}
        #endif
        if startGesture() {
            #if PREVIEW
            message("捏合已开启","用四指或五指捏合打开，张开收起。如果同时触发系统手势，右键点菜单栏九宫格，取消勾选捏合即可。")
            #else
            message("四指或五指手势已开启","用四指或五指捏合打开，张开收起。\n\n请到「系统设置 → 触控板 → 更多手势」关掉系统的「启动台」或「App」手势，避免同时弹出。若张开时桌面也出现，可关闭「显示桌面」。一捏启动台不会替你改系统设置。")
            #endif
        } else {
            message("暂时连不上触控板","连接触控板后再试。也可以用菜单栏九宫格或 ⌃⌥ 空格键打开。")
        }
    }
    func message(_ title:String,_ body:String) {
        grid.modal=true;defer {grid.modal=false}
        NSApp.unhideWithoutActivation();NSApp.activate(ignoringOtherApps:true)
        let alert=NSAlert();alert.messageText=title;alert.informativeText=body
        alert.window.level = .popUpMenu;alert.addButton(withTitle:"知道了");alert.runModal()
    }
    @objc func browseApps(){
        if !win.isVisible {show()}
        grid.closeFolder(animated:false)
        grid.search.stringValue="*"
        grid.filter()
        grid.search.selectText(nil)
    }
    @objc func help(){
        message(Edition.title,"点菜单栏九宫格或按 Control + Option + 空格打开。右键九宫格可设置四指或五指捏合。反向退回后松手即可取消。关闭「捏合动画跟随手势」可直接开关。\n\n双指横滑或拖动空白处翻页，松手前可以滑回来。搜索框输入 * 可平铺查看全部 App，按 Esc 恢复分组。\n\n输入名称或拼音搜索，回车打开。拖到另一图标中心建文件夹，拖到边缘调整顺序。按住图标可用滚轮跨页。点文件夹标题改名，拖出面板移回主屏幕。⌘Z 撤销。\n\n\(Edition.managementHelp)\n\n按 Esc 返回，⌘Q 退出。所有布局仅保存在本机。")
    }
    @objc func restoreApp(_ item:NSMenuItem){
        guard let key=item.representedObject as? String else {return}
        grid.setHidden(false,for:key)
    }
    @objc func restoreAll(){grid.setHidden(false,for:nil)}
    @objc func undoLayout(){grid.undoEdit()}
    @objc func refresh(){lib.scan();lib.save();grid.reset();grid.folders.prepare(in:grid);lastScan=Date();grid.notice("已刷新 · 共 \(lib.visibleApps.count) 个可见应用")}
    @objc func quit(){NSApp.terminate(nil)}
    @objc func exportLayout(){
        grid.modal=true;defer {grid.modal=false}
        let panel=NSSavePanel();panel.nameFieldStringValue=Edition.snapshotName;panel.allowedContentTypes=[.json];panel.level = .popUpMenu
        if panel.runModal() == .OK,let url=panel.url {
            do {try lib.layout.write(url)} catch {message("未能导出",error.localizedDescription)}
        }
    }
    @objc func importLayout(){
        grid.modal=true;defer {grid.modal=false}
        let panel=NSOpenPanel();panel.allowedContentTypes=[.json];panel.level = .popUpMenu
        #if PREVIEW
        panel.prompt="查看布局"
        #else
        panel.prompt="导入"
        #endif
        if panel.runModal() == .OK,let url=panel.url {
            do {applyImport(try Layout.read(url))}
            catch {message("未能读取布局","当前布局未改动。请选择自己导出的启动台布局文件。")}
        }
    }
    #if PREVIEW
    @objc func importFromMac() {
        grid.modal=true;defer {grid.modal=false}
        guard let previous=Layout.legacy() else {
            message("没找到可用的旧启动台布局","当前布局没有变化。旧记录可能不存在或当前系统无法读取。仍可拖动整理，或手动导入你保存的布局文件。")
            return
        }
        applyImport(previous)
    }
    func importAlert(_ layout:Layout) -> NSAlert {
        let alert=NSAlert()
        alert.messageText="将这份布局用于\(Edition.name)？"
        let groups=layout.tiles.filter{$0.isGroup}.count
        alert.informativeText="读到 \(layout.apps.count) 条应用记录和 \(groups) 个文件夹。可能有些应用已不在这台 Mac 上。\n\n导入会替换\(Edition.name)里的排列，保留最近一次导入前的副本。可用 ⌘Z 撤销，不会修改系统启动台。"
        alert.addButton(withTitle:"保留现在的布局")
        alert.addButton(withTitle:"导入")
        alert.window.level = .popUpMenu
        return alert
    }
    #endif
    func applyImport(_ layout:Layout) {
        #if PREVIEW
        guard importAlert(layout).runModal() == .alertSecondButtonReturn else {return}
        #endif
        do {
            try lib.replaceFromImport(layout)
            grid.reset();grid.folders.prepare(in:grid);lastScan=Date()
            #if PREVIEW
            let missing=lib.layout.apps.filter{lib.urls[$0.id]==nil}.count
            if missing>0 {grid.notice("已导入，有 \(missing) 项找不到对应应用。按 ⌘Z 撤销");return}
            #endif
            grid.notice("布局已导入，按 ⌘Z 撤销")
        } catch {message("未能导入布局","当前排列未改动。请检查备份文件和本机存储空间。")}
    }
}
let app=NSApplication.shared
let session=Session()
app.setActivationPolicy(.accessory);app.delegate=session
app.run()
