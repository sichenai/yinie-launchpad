import AppKit

func checkAppLaunchMotion(_ s:Session,_ require:@escaping(Bool,String)->Void) {
    guard CommandLine.arguments.contains("--motion-window") else {return}
    let g=s.grid!,a=s.appLaunch,w=s.win!,motion=s.motion!
    let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    let stage=motion.stage.layer!,bg=motion.backdrop.layer!
    func wait(_ t:Double){RunLoop.main.run(until:Date(timeIntervalSinceNow:t))}
    g.reset();w.orderFrontRegardless();wait(0.07)
    func checkFrame(_ item:Tile,_ label:String) {
        let index=g.slice.firstIndex(where:{$0.id==item.id})!
        let center=g.convert(g.point(index),to:w.contentView)
        var calls=0
        a.start(item,in:g,motion:motion){calls+=1}
        require(a.running && w.launching && !g.folderMotion.running,label+" begins without folder animation overlap")
        require(a.duration==(reduced ? 0.13:0.26),label+" uses configured duration")
        a.start(item,in:g,motion:motion){calls+=100}
        wait(a.duration*0.38)
        let opacity=stage.presentation()?.opacity ?? -1
        require(opacity>0 && opacity<1 && (bg.presentation()?.opacity ?? 0)>opacity,label+" fades the grid before its background")
        if reduced {
            require(a.icon==nil && stage.presentation()?.transform.m11==1,label+" respects reduced motion")
        } else {
            let live=a.icon?.presentation()
            require(live?.frame.contains(center)==true && (live?.transform.m11 ?? 0)>1,label+" expands the chosen icon in place")
        }
        wait(0.34)
        require(calls==1 && !a.running && !w.launching && stage.opacity==1 && bg.opacity==1 &&
                a.icon==nil && CATransform3DIsIdentity(stage.transform),label+" completes once and cleans up")
    }
    checkFrame(g.slice[2],"home")
    let group=g.slice.first{$0.isGroup}!
    g.showFolder(group.id)
    checkFrame(g.slice[0],"folder")
    g.closeFolder(animated:false)
    g.search.stringValue="ynysgj";g.filter();w.displayIfNeeded()
    checkFrame(g.slice[0],"search")
    a.start(g.slice[0],in:g,motion:motion){ require(false,"stale app launch completion") }
    wait(0.04)
    a.cancel()
    wait(0.31)
    require(!a.running && !w.launching && w.isVisible && stage.opacity==1,"interruption leaves a responsive launcher")
    g.reset();w.orderOut(nil)
}
