import AppKit
import QuartzCore

// This measures synchronous handling of synthetic deltas, not displayed frames.
func checkPagingPerformance(_ lib:Library,_ require:(Bool,String)->Void) {
    let rect=NSRect(x:0,y:0,width:3840,height:2160)
    let win=LauncherWindow(contentRect:rect,styleMask:.borderless,backing:.buffered,defer:false)
    win.isReleasedWhenClosed=false
    defer {win.close()}
    let g=Grid(lib:lib,rect:rect)
    g.wantsLayer=true
    win.grid=g;win.contentView=g
    let saved=lib.layout, urls=lib.urls
    defer {lib.layout=saved;lib.urls=urls}
    let items=(0..<(5*g.capacity)).map {Tile(id:"paging-\($0)",title:"Sample \($0)")}
    let icon=URL(fileURLWithPath:"/System/Applications/Calculator.app")
    lib.layout=Layout(tiles:items)
    lib.urls=Dictionary(uniqueKeysWithValues:items.map {($0.id,icon)})
    g.enablePaging()
    guard let pager=g.pager else {require(false,"missing large page canvas");return}
    require(!win.isVisible && g.bounds.size==rect.size && pager.mountedPages==[0,1],
            "3840 x 2160 point grid starts with the first two pages")

    var t=ProcessInfo.processInfo.systemUptime
    func feed(_ dx:CGFloat,_ phase:NSEvent.Phase) {
        t+=1.0/120
        pager.handle(dx:dx,dy:0,time:t,phase:phase,momentum:[],precise:true)
    }
    let built=pager.builtPages
    feed(-8,.began)
    var samples=[Double]()
    for _ in 0..<240 {
        let start=CACurrentMediaTime()
        feed(-4,.changed)
        samples.append((CACurrentMediaTime()-start)*1_000_000)
    }
    samples.sort()
    print(String(format:"Paging 3840x2160 pt, 240 changed events: median %.2f us, p95 %.2f us, rebuilt %d pages",
                 samples[119],samples[227],pager.builtPages-built))
    require(pager.tracking && pager.displacement == -968 && pager.builtPages==built,
            "large grid tracks every delta without rebuilding pages")
    feed(0,.ended)
    require(g.page==1,"large grid advances once on release")

    // Interrupt two releases in succession, then reverse before the last one settles.
    for expected in 2...3 {
        feed(-48,.began);feed(-48,.changed);feed(0,.ended)
        require(g.page==expected,"rapid swipe reaches page \(expected+1)")
    }
    let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    require(pager.settling == !reduced,"release animation respects reduced motion")
    feed(48,.began)
    let caught=pager.displacement
    feed(48,.changed)
    require(pager.tracking && !pager.settling && abs(pager.displacement-caught-48)<0.01,
            "reverse swipe takes control of the moving pages")
    feed(0,.ended)
    CATransaction.flush()
    let limit=CACurrentMediaTime()+2
    while pager.inFlight && CACurrentMediaTime()<limit {
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
    }
    require(!pager.inFlight && g.page==2 && pager.mountedPages==[1,2,3] && pager.displacement==0,
            "final release prunes distant pages and ignores stale completions")
    guard let cell=pager.firstCellFrame else {require(false,"missing settled cell");return}
    let center=NSPoint(x:cell.midX,y:cell.midY)
    require(!win.isVisible && abs(center.x-g.point(0).x)<1 && abs(center.y-g.point(0).y)<1 &&
            g.hit(center)==0 && g.slice.first==items[2*g.capacity],
            "settled page, icon layer and hit test agree on the large grid")
}
