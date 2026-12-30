import AppKit

// Synthetic scroll deltas, in points, and monotonic timestamps in seconds.
func checkPaging(_ require:(Bool,String)->Void) {
    let swipe=PageSwipe()
    let width:CGFloat=1200
    @discardableResult
    func feed(_ time:Double,_ dx:CGFloat,_ phase:NSEvent.Phase = .changed,
              page:Int=1,offset:CGFloat=0,momentum:NSEvent.Phase=[])->SwipeAction {
        swipe.feed(dx:dx,dy:0,time:time,phase:phase,momentum:momentum,precise:true,
                   page:page,pages:3,width:width,startingOffset:offset)
    }
    func offset(_ action:SwipeAction)->CGFloat {
        guard case .move(let x)=action,swipe.tracking else {return .nan}
        return x
    }
    func speed(_ action:SwipeAction,step:Int)->CGFloat {
        guard case .finish(let change,let v)=action,change==step,!swipe.tracking else {return .nan}
        return v
    }
    func ignored(_ action:SwipeAction)->Bool {
        if case .none=action {return true}
        return false
    }

    feed(0,0,.began,page:0)
    require(offset(feed(0.020,-24,page:0)) == -24,"horizontal swipe follows the fingers")
    let flick=speed(feed(0.025,0,.ended,page:0),step:1)
    require(abs(flick+1200)<0.01,"short flick advances one page with measured velocity")
    guard flick.isFinite else {return}
    require(ignored(feed(0.030,-900,[],momentum:.changed)) && !swipe.tracking,
            "scroll inertia cannot start another page turn")

    // A second swipe can catch the animated rail more than a page away.
    let caught=offset(feed(0.05,-30,.began,offset:width+80))
    require(caught==width+50 && offset(feed(0.065,-48))==width+2,
            "interruption preserves the presented position")
    require(speed(feed(0.07,0,.ended),step:1)<0,"successive swipes use their own travel")

    feed(1,-45,.began)
    require(speed(feed(1.6,0,.ended),step:0)==0,"a held short drag returns from rest")
    feed(2,-400,.began)
    feed(2.350,40)
    feed(2.365,40)
    require(speed(feed(2.370,0,.ended),step:0)>1000,"reversal after a pause cancels a long drag")
    feed(3,-400,.began)
    require(offset(feed(6.1,100)) == -300 && offset(feed(6.2,300))==0 &&
            speed(feed(6.3,0,.ended),step:0).isFinite,
            "a continuous swipe can reverse to its origin after a 3.1 second pause")
    feed(7,-400,.began)
    require(speed(feed(7.05,0,.cancelled),step:0)==0,"cancellation returns even a long swipe to its origin")
    feed(8,-400,.began)
    require(speed(feed(8.2,900,[],momentum:.began),step:1).isFinite,
            "momentum begins after a missing end and commits only the original finger travel")
    require(ignored(feed(8.21,-900,[],momentum:.changed)) &&
            ignored(feed(8.22,0,[],momentum:.ended)) && ignored(feed(8.23,0,.ended)) && !swipe.tracking,
            "momentum and a late end cannot finish a swipe twice")

    for page in [0,2] {
        let t=Double(9+page)
        let direction:CGFloat=page==0 ? 1:-1
        let edge=direction*offset(feed(t,150*direction,.began,page:page))
        let returned=offset(feed(t+0.02,-150*direction,page:page))
        require(edge>0 && edge<150 && abs(returned)<0.001,"page \(page) edge resistance is reversible")
        feed(t+0.04,300*direction,page:page)
        require(speed(feed(t+0.05,0,.ended,page:page),step:0).isFinite,"cannot turn past page \(page)")
    }

    let whole=PageSpring(from:0,to:-width,velocity:0,width:width)
    let short=PageSpring(from:width*0.1,to:0,velocity:0,width:width)
    require(abs(whole.sample(at:0.26).x+width)<0.05*width && short.duration<whole.duration,
            "a full turn covers 95 percent by launch time and short returns finish sooner")
    // Check the actual derivative near lift, independently of sample(at: 0).
    // Cover a launch from rest, both directions and braking close to the target.
    let cases:[(CGFloat,CGFloat)]=[(900,0),(-900,flick),(900,-600),(40,4200)]
    for (distance,v) in cases {
        let spring=PageSpring(from:-width,to:-width+distance,velocity:v,width:width)
        let h=0.000001
        let dx=spring.sample(at:h).x-spring.start
        let dx2=spring.sample(at:2*h).x-spring.start
        let initial=(4*dx-dx2)/CGFloat(2*h)
        require(abs(initial-v)<0.1,"page spring preserves lift speed \(v) pt/s")
        let values=spring.positions().map { CGFloat($0.doubleValue) }
        let end=spring.sample(at:spring.duration)
        let direction:CGFloat=distance>0 ? 1:-1
        let bounded=values.allSatisfy { $0.isFinite && ($0-spring.target)*direction<0.012*width }
        require(values.count>=2 && values.first==spring.start && values.last==spring.target &&
                bounded && abs(values[values.count-2]-spring.target)<0.25 && end.velocity==0,
                "page spring limits overshoot and stops smoothly from \(v) pt/s")
    }
}

// Exercise the same layer host as the running launcher in a separate hidden
// window. The legacy bitmap snapshots elsewhere still cover the drag fallback.
func checkPageLayers(_ lib:Library, _ require:(Bool,String)->Void) {
    let seed=lib.layout
    defer {lib.layout=seed}
    lib.layout=Layout(tiles:seed.apps)
    let rect=NSRect(x:0,y:0,width:1280,height:720)
    let win=LauncherWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
    win.isReleasedWhenClosed=false
    defer {win.close()}
    let g=Grid(lib:lib,rect:rect)
    g.wantsLayer=true
    let scene=Session()
    scene.grid=g;scene.lib=lib;scene.win=win;win.grid=g
    scene.motion=LaunchMotion(window:win,grid:g)
    g.enablePaging()
    guard let pager=g.pager else { require(false,"missing page layer host");return }
    func aligned()->Bool {
        guard let actual=pager.firstCellFrame else {return false}
        let expected=g.frameAt(0)
        return abs(actual.midX-expected.midX)<1 && abs(actual.midY-expected.midY)<1 &&
               g.hit(NSPoint(x:actual.midX,y:actual.midY))==0
    }
    require(aligned() && pager.mountedPages==[0,1],"current and adjacent page use grid coordinates")
    #if PREVIEW
    for width in [512,1280] {
        win.setContentSize(NSSize(width:width,height:720))
        g.reset()
        let before=g.frameAt(0)
        g.setGuide(GestureGuide(session:scene))
        require(g.frameAt(0) != before && aligned(),"guide moves layers with hit targets at width \(width)")
        g.setGuide(nil)
        require(g.frameAt(0)==before && aligned(),"dismiss guide restores layer geometry at width \(width)")
    }
    #endif
    let built=pager.builtPages
    let t=ProcessInfo.processInfo.systemUptime
    for i in 0..<48 {
        pager.handle(dx:-7,dy:0,time:t+Double(i)/120,phase:i==0 ? .began:.changed,momentum:[],precise:true)
    }
    require(pager.tracking && pager.displacement == -336 && pager.builtPages==built,
            "finger movement translates existing layers without rebuilding a page")
    pager.handle(dx:0,dy:0,time:t+0.41,phase:.ended,momentum:[],precise:true)
    require(g.page==1 && g.slice.first==seed.apps[35],"release commits the same logical page as the grid")
    g.reset()
    require(g.page==0 && !pager.inFlight && pager.displacement==0 && !win.isVisible,
            "reset cancels the release without presenting a test window")
    checkPagingInput(g,pager,win,require)
    lib.layout=seed
    lib.layout.setHidden(true,for:seed.apps[0].id)
    let grouped=lib.layout
    g.reset()
    g.search.stringValue="＊";g.filter()
    require(g.results==lib.visibleApps && !g.tiles.contains(seed.apps[0]) && g.pages>1,
            "flat view includes apps in folders, skips hidden ones and accepts a full-width star")
    g.turn(1);g.back()
    require(g.results==nil && g.page==0 && lib.layout==grouped && g.tiles.contains(where:{$0.isGroup}),
            "leaving flat view restores original folders without a layout edit")
}

private func checkPagingInput(_ g:Grid,_ pager:PageCanvas,_ win:LauncherWindow,
                              _ require:(Bool,String)->Void) {
    // Three full pages even on a Mac with fewer than 71 installed applications.
    let tiles=(0..<105).map { Tile(id:"sample-\($0)",title:"Demo \($0)") }
    let layout=g.lib.layout, urls=g.lib.urls
    defer {g.launch=nil;g.lib.layout=layout;g.lib.urls=urls}
    g.lib.layout=Layout(tiles:tiles)
    g.lib.urls=Dictionary(uniqueKeysWithValues:tiles.map { ($0.id,Bundle.main.bundleURL) })
    var requests=[String]()
    g.launch={ tile,_ in requests.append(tile.id) }
    g.reset()
    require(!win.isVisible && g.pages==3 && g.capacity==35,"three hidden pages for combined paging inputs")

    func mouse(_ type:NSEvent.EventType,_ point:NSPoint) {
        let event=NSEvent.mouseEvent(with:type,location:g.convert(point,to:nil),modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,
            context:nil,eventNumber:1,clickCount:1,pressure:1)!
        switch type {
        case .leftMouseDown:g.mouseDown(with:event)
        case .leftMouseDragged:g.mouseDragged(with:event)
        case .leftMouseUp:g.mouseUp(with:event)
        default:break
        }
    }

    // Reproduce the previous timeout while keeping the event loop responsive.
    func blank(_ x:CGFloat)->NSPoint { NSPoint(x:x,y:16) }
    mouse(.leftMouseDown,blank(1120))
    mouse(.leftMouseDragged,blank(820))
    require(pager.tracking && pager.displacement == -300,"background drag starts tracking")
    RunLoop.main.run(until:Date(timeIntervalSinceNow:3.1))
    require(g.page==0 && pager.tracking && pager.displacement == -300,
            "holding the mouse still for 3.1 seconds does not commit a page")
    if let folder=ProcessInfo.processInfo.environment["PINCHGRID_CHECK_IMAGES"],
       let surface=win.contentView,let layer=surface.layer,let image=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:1280,pixelsHigh:720,
            bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
       let context=NSGraphicsContext(bitmapImageRep:image)?.cgContext {
        // Only simulated tiles backed by this test bundle, never the user's desktop.
        surface.layoutSubtreeIfNeeded()
        surface.displayIfNeeded()
        context.setFillColor(NSColor.darkGray.cgColor);context.fill(surface.bounds)
        layer.render(in:context)
        let target=URL(fileURLWithPath:folder).appendingPathComponent("paging.png")
        try! image.representation(using:.png,properties:[:])!.write(to:target)
    }
    mouse(.leftMouseDragged,blank(520))
    require(g.page==0 && pager.displacement == -600,"drag after a pause retains the original displacement")
    mouse(.leftMouseUp,blank(520))
    require(g.page==1 && !pager.tracking,"one continuous background drag advances only one page")
    g.reset()

    func enter(_ code:UInt16) {
        let text=code==36 ? "\r":"\u{3}"
        let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:code==36 ? []:.numericPad,
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,
            context:nil,characters:text,charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!
        win.sendEvent(event)
    }
    // A full page is visible, but the gesture has not sent its end event yet.
    let time=ProcessInfo.processInfo.systemUptime
    pager.handle(dx:-g.bounds.width,dy:0,time:time,phase:.began,momentum:[],precise:true)
    require(pager.tracking && pager.displacement == -g.bounds.width && !pager.acceptTap(),
            "full-width swipe still awaits release")
    enter(36);enter(76)
    require(requests.isEmpty && pager.tracking,"Return and keypad Enter cannot launch the page sliding out")
    pager.handle(dx:0,dy:0,time:time+0.1,phase:.ended,momentum:[],precise:true)
    enter(36);enter(76)
    require(g.page==1 && !pager.inFlight && requests==[tiles[35].id,tiles[35].id],
            "both Enter keys launch the visible page after release")
    g.reset()

    // The layer host also has to forward the first momentum event to PageSwipe.
    pager.handle(dx:-400,dy:0,time:time+1,phase:.began,momentum:[],precise:true)
    pager.handle(dx:-150,dy:0,time:time+1.2,phase:[],momentum:.began,precise:true)
    require(!pager.tracking && g.page==1,"first momentum frame releases a swipe missing its end")
    pager.handle(dx:-900,dy:0,time:time+1.3,phase:[],momentum:.changed,precise:true)
    pager.handle(dx:0,dy:0,time:time+1.4,phase:[],momentum:.ended,precise:true)
    require(!pager.tracking && g.page==1,"inertia cannot advance the grid again")
    g.reset()

    mouse(.leftMouseDown,g.point(0))
    mouse(.leftMouseDragged,g.point(1))
    require(g.dragging && g.active==tiles[0] && g.edgeDir==0,"icon drag starts away from the screen edge")
    let wheel=CGEvent(scrollWheelEvent2Source:nil,units:.line,wheelCount:1,wheel1:-3,wheel2:0,wheel3:0)!
    win.sendEvent(NSEvent(cgEvent:wheel)!)
    require(g.dragging && g.active==tiles[0] && g.page==1,"wheel carries the held icon to the next page")
    win.sendEvent(NSEvent(cgEvent:wheel)!)
    require(g.page==1,"one wheel burst cannot carry the icon across two pages")
    // Release outside the canvas to avoid editing or saving the test layout.
    mouse(.leftMouseUp,blank(520))
    require(!g.dragging && g.active==nil && !pager.isHidden && !pager.inFlight &&
            g.page==1 && g.slice.first==tiles[35] && pager.displacement==0 &&
            pager.mountedPages==[0,1,2] && g.lib.layout.tiles==tiles && !win.isVisible,
            "release restores the page layers at the wheel destination without changing the layout")
}

func checkLivePaging(_ scene:Session,_ require:(Bool,String)->Void) {
    guard CommandLine.arguments.contains("--motion-window") else {return}
    let g=scene.grid!, w=scene.win!, layout=g.lib.layout
    g.reset();w.orderFrontRegardless()
    defer {g.reset();w.orderOut(nil)}
    scene.configureMenu()
    guard let item=scene.menu.item(withTitle:"平铺查看全部 App"),let pager=g.pager else {
        require(false,"flat view menu and pager present");return
    }
    scene.menu.performActionForItem(at:scene.menu.index(of:item))
    require(g.pages>=2 && g.results==g.lib.visibleApps && g.search.stringValue=="*",
            "flat view menu reveals multiple pages from a grouped home screen")
    let deadline=CACurrentMediaTime()+3
    while !pager.renderedFirstIcon && CACurrentMediaTime()<deadline {
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
    }
    require(pager.renderedFirstIcon,"background rasterization populates a visible icon layer")
    let t=ProcessInfo.processInfo.systemUptime
    pager.handle(dx:-g.bounds.width*0.35,dy:0,time:t,phase:.began,momentum:[],precise:true)
    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.08))
    require(abs((pager.displayedOffset ?? 0)+g.bounds.width*0.35)<1,
            "the live layer follows the simulated fingers")
    pager.handle(dx:0,dy:0,time:t+0.12,phase:.ended,momentum:[],precise:true)
    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.09))
    if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        let offset=pager.displayedOffset ?? 0
        require(offset>0 && offset<g.bounds.width*0.65 && !pager.acceptTap(),
                "the spring crosses a visible intermediate frame before accepting taps")
    }
    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.55))
    require(g.page==1 && pager.acceptTap() && !pager.inFlight && abs(pager.displayedOffset ?? .infinity)<1,
            "the live grid settles exactly on the second page")
    g.back()
    require(g.search.stringValue.isEmpty && g.results==nil && g.lib.layout==layout && g.page==0,
            "Esc from all apps restores groups in the live window")
}
