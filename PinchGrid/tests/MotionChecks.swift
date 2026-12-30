import AppKit
// Return the rebound frames for a second pass in the live AppKit event loop.
func checkMotion(_ s:Session,_ require:@escaping(Bool,String)->Void) -> [GestureFrame] {
    let fiveFingerFrames=checkPinchCounts(require)
    var p=Pinch()
    func sample(_ size:Double,_ time:Double,_ n:Int=4,_ x:Double=0)->GestureFrame? {
        var points=[Int32:CGPoint]()
        for i in 0..<n {points[Int32(i)]=CGPoint(x:0.5+x+(i%2==0 ? -size:size),y:0.5+(i<2 ? -size:size))}
        p.update(points,time:time)
        return p.event
    }
    require(sample(0.16,0)==nil && sample(0.16,0.04,4,0.13)==nil,"no animation during pure swipe")
    let start=sample(0.14,0.07)!
    let middle=sample(0.123,0.1)!
    let hold=sample(0.123,1.6)!
    let back=sample(0.155,1.7)!
    let end=sample(0,1.74,0)!
    require(start.phase == .began && start.opening && start.visibility>0 && start.visibility<middle.visibility,"partial pinch starts before commitment")
    require(middle.commit && middle.visibility<1 && middle.visibility==hold.visibility,"pause keeps exact progress")
    require(back.visibility<middle.visibility && end.phase == .ended && !end.commit,"reverse and release cancels preview")
    _=sample(0.16,2)
    let fast=sample(0.082,2.05)!
    let lifted=sample(0,2.10,3)!
    require(fast.visibility==1 && lifted.phase == .ended && lifted.commit && lifted.opening,"fast pinch and first finger lifted")
    require(sample(0.16,2.11)==nil && sample(0.08,2.18)==nil,"no double trigger during lift")
    _=sample(0,2.19,0)
    _=sample(0.08,2.3)
    let partial=sample(0.115,2.35)!
    let full=sample(0.16,2.4)!
    let release=sample(0,2.45,0)!
    require(!partial.opening && partial.visibility>full.visibility && release.commit && !release.opening,"outward spread reverses the transition")
    let motion=s.motion!
    motion.begin(3,start,timeout:{})
    let first=motion.stage.layer!.transform.m11
    motion.update(middle)
    let scale=motion.stage.layer!.transform.m11
    require(motion.visibility==middle.visibility && motion.stage.layer!.opacity>0 && motion.stage.layer!.opacity<1,"layer opacity tied to travel")
    require(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? first==1 && scale==1 : first>scale && scale>1,"grid scales inward or honors reduced motion")
    require(CATransform3DIsIdentity(motion.backdrop.layer!.transform) && motion.backdrop.layer!.opacity<1,"wallpaper remains stationary")
    motion.update(hold)
    require(motion.stage.layer!.transform.m11==scale,"finger hold leaves scale unchanged")
    motion.update(back)
    require(motion.visibility==0 && motion.stage.layer!.opacity==0,"reversal fades to desktop")
    motion.reset()
    require(!motion.busy && !s.win.ignoresMouseEvents && CATransform3DIsIdentity(motion.stage.layer!.transform),"reset restores mouse and geometry")
    motion.begin(3,start,timeout:{})
    motion.settle(visible:true) {require(false,"obsolete completion")}
    motion.reset()
    require(!motion.busy,"interruption invalidates completion")
    guard CommandLine.arguments.contains("--motion-window") else {return []}
    func drive(_ frame:GestureFrame,_ interval:TimeInterval=0.06) {
        s.handleGesture(3,frame,0)
        RunLoop.current.run(until:Date(timeIntervalSinceNow:interval))
    }
    drive(start)
    require(s.win.isVisible && !s.win.isKeyWindow && s.win.ignoresMouseEvents,"preview displayed without stealing focus")
    drive(middle)
    require(abs(motion.stage.layer!.transform.m11-scale)<0.001 && s.win.isVisible,"visible window follows progress")
    drive(back);drive(end,0.18)
    require(!s.win.isVisible && !motion.busy,"reversing returns to desktop")
    drive(start);drive(middle)
    drive(GestureFrame(phase:.ended,opening:true,travel:middle.travel,commit:true),0.30)
    require(s.win.isVisible && !motion.busy && !s.win.ignoresMouseEvents,"release completes visible window")
    drive(partial);drive(full);drive(release,0.16)
    require(!s.win.isVisible && !motion.busy,"spread dismisses window")
    // The fingers relax slightly after crossing the opening threshold.
    _=sample(0.16,3)
    drive(sample(0.14,3.025)!,0.035)
    drive(sample(0.123,3.060)!,0.030)
    let rebound=sample(0.139,3.090)!
    drive(rebound,0.020)
    require(!rebound.commit && motion.visibility==rebound.visibility && !s.win.isKeyWindow,
            "rebound follows fingers below threshold without taking focus")
    drive(sample(0,3.110,0)!,0.30)
    require(s.win.isVisible && !motion.busy && !s.win.ignoresMouseEvents,
            "quick pinch with rebound leaves an interactive window open")
    drive(partial);drive(full);drive(release,0.16)
    require(!s.win.isVisible && !motion.busy,"next spread still dismisses after rebound")
    // First gesture after inactivity. Preview at 25 ms, threshold at 115 ms.
    // The 1.4.2 preview clock expired before this very small outward movement ended.
    p=Pinch()
    s.lastScan = .distantPast
    _=sample(0.16,120)
    let approach=sample(0.14,120.025)!
    drive(approach,0.055)
    let nearly=sample(0.136,120.080)!
    drive(nearly,0.035)
    let peak=sample(0.131,120.115)!
    drive(peak,0.045)
    let relaxed=sample(0.137,120.160)!
    drive(relaxed,0.030)
    require(peak.commit && !relaxed.commit && motion.visibility==relaxed.visibility
            && s.win.isVisible && s.win.ignoresMouseEvents,"first quick pinch tracks a slight reversal")
    let lift=sample(0,120.190,3)!
    drive(lift,0.35)
    require(s.win.isVisible && !motion.busy && !s.win.ignoresMouseEvents,
            "staggered release after the old timeout keeps the grid interactive")
    print("rebound during setup",NSApp.isRunning,NSApp.isActive,s.win.isKeyWindow,s.win.firstResponder is NSTextView)
    _=sample(0,120.210,0)
    drive(partial);drive(full);drive(release,0.20)
    require(!s.win.isVisible && !motion.busy,"a separate spread still closes the grid")
    _=sample(0.16,121)
    drive(sample(0.13,121.050)!,0.040)
    drive(sample(0.155,121.090)!,0.020)
    drive(sample(0,121.110,0)!,0.20)
    require(!s.win.isVisible && !motion.busy,"a clear quick reversal still cancels the opening")
    for frame in fiveFingerFrames {
        drive(frame,frame.phase == .ended ? 0.18 : 0.04)
        if frame.phase == .ended {
            require(!motion.busy && s.win.isVisible==frame.opening,
                    frame.opening ? "five-finger trajectory opens the window":"five-finger trajectory dismisses the window")
        }
    }
    return [approach,nearly,peak,relaxed,lift]
}
