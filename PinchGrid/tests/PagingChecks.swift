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
    require(ignored(swipe.expire(time:1.5)) && swipe.tracking,"a pause holds the current offset")
    require(speed(feed(1.6,0,.ended),step:0)==0,"a held short drag returns from rest")
    feed(2,-400,.began)
    feed(2.350,40)
    feed(2.365,40)
    require(speed(feed(2.370,0,.ended),step:0)>1000,"reversal after a pause cancels a long drag")
    feed(3,-3*width,.began)
    require(speed(swipe.expire(time:3+swipe.idleTimeout),step:1)==0,
            "a lost end event settles at most one page away")

    for page in [0,2] {
        let direction:CGFloat=page==0 ? 1:-1
        let edge=direction*offset(feed(4,150*direction,.began,page:page))
        let returned=offset(feed(4.02,-150*direction,page:page))
        require(edge>0 && edge<150 && abs(returned)<0.001,"page \(page) edge resistance is reversible")
        feed(4.04,300*direction,page:page)
        require(speed(feed(4.05,0,.ended,page:page),step:0).isFinite,"cannot turn past page \(page)")
    }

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
}
