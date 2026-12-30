import AppKit

// Reuse the same ease-out for the last part of a pinch, an opening folder
// and the icon that lifts on launch. Direct manipulation stays linear.
enum LauncherEasing {
    static let expand=CAMediaTimingFunction(controlPoints:0.19,0.76,0.26,1)
}

// An input frame supplies a position, not a request to play a timed animation.
// Core Animation only interpolates after the fingers have lifted.
final class LaunchMotion {
    unowned let window:LauncherWindow
    let backdrop:Backdrop
    let stage:NSView
    private(set) var device:UInt?
    private(set) var opening=false
    private(set) var settling=false
    private(set) var visibility:CGFloat=1
    private var serial=0
    private var watchdog:Timer?
    private var lastFrame=0.0
    private var reduced=false
    var busy:Bool {device != nil || settling}

    init(window:LauncherWindow,grid:Grid) {
        self.window=window
        let root=NSView(frame:grid.bounds)
        root.wantsLayer=true
        root.layer?.masksToBounds=true
        backdrop=Backdrop(frame:grid.bounds)
        stage=NSView(frame:grid.bounds)
        for v in [backdrop,stage] {
            v.wantsLayer=true
            v.autoresizingMask=[.width,.height]
            root.addSubview(v)
        }
        stage.addSubview(grid)
        grid.backdrop=backdrop
        window.contentView=root
    }
    func begin(_ id:UInt,_ frame:GestureFrame,timeout:@escaping ()->Void) {
        reset()
        device=id;opening=frame.opening
        reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        window.ignoresMouseEvents=true
        update(frame)
        let timer=Timer(timeInterval:0.5,repeats:true) { [weak self] _ in
            if let self=self,self.device != nil,CACurrentMediaTime()-self.lastFrame>4 {timeout()}
        }
        RunLoop.main.add(timer,forMode:.common)
        watchdog=timer
    }
    func update(_ frame:GestureFrame) {
        lastFrame=CACurrentMediaTime()
        if frame.visibility != visibility || frame.phase == .began {apply(frame.visibility)}
    }
    func reset(){
        serial &+= 1
        watchdog?.invalidate();watchdog=nil
        device=nil;settling=false
        window.ignoresMouseEvents=false
        for layer in [backdrop.layer,stage.layer] {
            layer?.removeAnimation(forKey:"followOpacity")
            layer?.removeAnimation(forKey:"followScale")
        }
        apply(1)
    }
    func settle(visible:Bool,completion:@escaping ()->Void) {
        watchdog?.invalidate();watchdog=nil
        settling=true;device=nil
        let token=serial
        let target:CGFloat=visible ? 1:0
        let remaining=abs(target-visibility)
        if remaining<0.015 {
            apply(target)
            settling=false;completion();return
        }
        let duration=0.055+0.095*Double(remaining)
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self=self,self.serial==token,self.settling else {return}
            self.settling=false;completion()
        }
        apply(target,duration:duration)
        CATransaction.commit()
    }
    private func apply(_ fraction:CGFloat,duration:Double=0) {
        visibility=max(0,min(1,fraction))
        let p=visibility
        let scale:CGFloat=reduced ? 1:1+0.31*(1-p)
        guard let bg=backdrop.layer,let fg=stage.layer else {return}
        // AppKit can choose a non-central layer anchor. Scale around the display centre.
        let offsetX=(0.5-fg.anchorPoint.x)*fg.bounds.width*(1-scale)
        let offsetY=(0.5-fg.anchorPoint.y)*fg.bounds.height*(1-scale)
        let transform=CATransform3DMakeAffineTransform(CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:offsetX,ty:offsetY))
        let bgAlpha=Float(p*(1.65-0.65*p)),fgAlpha=Float(p*(1.25-0.25*p))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if duration>0 {
            func animate(_ layer:CALayer,_ key:String,_ start:Any,_ end:Any,_ tag:String) {
                let animation=CABasicAnimation(keyPath:key)
                animation.fromValue=start;animation.toValue=end;animation.duration=duration
                animation.timingFunction=LauncherEasing.expand
                layer.add(animation,forKey:tag)
            }
            animate(bg,"opacity",bg.opacity,bgAlpha,"followOpacity")
            animate(fg,"opacity",fg.opacity,fgAlpha,"followOpacity")
            animate(fg,"transform",NSValue(caTransform3D:fg.transform),NSValue(caTransform3D:transform),"followScale")
        }
        bg.opacity=bgAlpha;fg.opacity=fgAlpha;fg.transform=transform
        CATransaction.commit()
    }
}

extension Session {
    func handleGesture(_ device:UInt,_ frame:GestureFrame,_ instant:Int) {
        guard !appLaunch.running else {return}
        if !followsFingers {
            guard !grid.modal,!grid.dragging,!showingMenu else {return}
            if instant>0 && !win.isVisible {show()}
            else if instant<0 && win.isVisible {hide()}
            return
        }
        switch frame.phase {
        case .began:
            guard !grid.modal,!grid.dragging,!showingMenu,!motion.busy,
                  frame.opening != win.isVisible else {return}
            grid.pager?.stop()
            if frame.opening {prepareWindow()}
            motion.begin(device,frame) { [weak self] in self?.cancelMotion() }
            // Do not steal focus from the current app during a preview that might be cancelled.
            if frame.opening {win.orderFrontRegardless()}
        case .moved:
            guard motion.device==device else {return}
            motion.update(frame)
        case .ended:
            guard motion.device==device else {return}
            let visible=frame.commit ? frame.opening : !frame.opening
            motion.settle(visible:visible) { [weak self] in self?.finishMotion(visible) }
        }
    }
    func cancelMotion(){
        if motion?.busy==true {finishMotion(!motion.opening)}
    }
    private func finishMotion(_ visible:Bool) {
        let opening=motion.opening
        if visible {
            motion.reset()
            if opening {activateWindow()}
        } else if opening {
            win.orderOut(nil);motion.reset();priorApp=nil
        } else {hide()}
    }
}
