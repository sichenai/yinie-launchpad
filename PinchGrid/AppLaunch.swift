import AppKit

// The target app starts immediately. Animate only our own layers; an app that
// takes focus before the animation ends must not cause a hard cut or focus bounce.
final class AppLaunch {
    private(set) var running=false
    private(set) var duration:TimeInterval=0
    private(set) var icon:CALayer?
    private var serial=0
    private weak var stage:CALayer?
    private weak var background:CALayer?
    private weak var window:LauncherWindow?

    func cancel() {
        guard running else {return}
        serial &+= 1
        running=false
        window?.launching=false
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stage?.removeAnimation(forKey:"exitFade")
        stage?.removeAnimation(forKey:"exitZoom")
        background?.removeAnimation(forKey:"exitFade")
        stage?.opacity=1;stage?.transform=CATransform3DIdentity
        background?.opacity=1
        icon?.removeFromSuperlayer();icon=nil
        CATransaction.commit()
    }
    private func lift(_ tile:Tile,in grid:Grid,at frame:CGRect,host:NSView) -> CALayer? {
        guard let layer=host.layer else {return nil}
        // Use the same renderer as the grid, including today's calendar icon.
        let scale=grid.window?.backingScaleFactor ?? 1
        let pixels=Int(ceil(frame.width*scale*1.4))
        guard pixels>0,let bitmap=CGContext(data:nil,width:pixels,height:pixels,bitsPerComponent:8,
                bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else {return nil}
        NSGraphicsContext.saveGraphicsState()
        bitmap.translateBy(x:0,y:CGFloat(pixels))
        bitmap.scaleBy(x:CGFloat(pixels)/frame.width,y:-CGFloat(pixels)/frame.height)
        NSGraphicsContext.current=NSGraphicsContext(cgContext:bitmap,flipped:true)
        bitmap.interpolationQuality = .high
        grid.drawTile(tile,CGRect(origin:.zero,size:frame.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let image=bitmap.makeImage() else {return nil}
        let lifted=CALayer()
        lifted.frame=host.convert(frame,from:grid)
        lifted.contents=image;lifted.zPosition=20
        layer.addSublayer(lifted)
        return lifted
    }
    func start(_ tile:Tile,in grid:Grid,motion:LaunchMotion,completion:@escaping ()->Void) {
        guard !running else {return}
        guard let host=motion.window.contentView,let fg=motion.stage.layer,
              let bg=motion.backdrop.layer else {completion();return}
        grid.folderMotion.cancel()
        grid.layer?.removeAnimation(forKey:"turn")
        window=motion.window;window?.launching=true
        stage=fg;background=bg
        running=true;serial &+= 1
        let token=serial
        let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        duration=reduced ? 0.13:0.26
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self=self,self.running,self.serial==token else {return}
            completion()
            self.cancel()
        }
        func fade(_ l:CALayer,_ stop:Double,_ hold:Double) {
            let a=CAKeyframeAnimation(keyPath:"opacity")
            a.values=[1,1,0,0]
            a.keyTimes=[0,NSNumber(value:hold),NSNumber(value:stop),1]
            a.timingFunctions=[.init(name:.linear),.init(name:.easeInEaseOut),.init(name:.linear)]
            a.duration=duration
            l.opacity=0;l.add(a,forKey:"exitFade")
        }
        fade(fg,0.83,0.03)
        fade(bg,0.99,0.12)
        if !reduced,let i=grid.slice.firstIndex(where:{$0.id==tile.id}) {
            let frame=grid.frameAt(i)
            let point=motion.stage.convert(CGPoint(x:frame.midX,y:frame.midY),from:grid)
            // Keep the selected app stationary as the surrounding icons recede.
            let scale:CGFloat=1.065
            let tx=(point.x-fg.anchorPoint.x*fg.bounds.width)*(1-scale)
            let ty=(point.y-fg.anchorPoint.y*fg.bounds.height)*(1-scale)
            let zoom=CABasicAnimation(keyPath:"transform")
            zoom.fromValue=NSValue(caTransform3D:CATransform3DIdentity)
            fg.transform=CATransform3DMakeAffineTransform(CGAffineTransform(a:scale,b:0,c:0,d:scale,tx:tx,ty:ty))
            zoom.toValue=NSValue(caTransform3D:fg.transform)
            zoom.timingFunction=CAMediaTimingFunction(controlPoints:0.2,0.7,0.28,1)
            zoom.duration=duration
            fg.add(zoom,forKey:"exitZoom")
            if let lifted=lift(tile,in:grid,at:frame,host:host) {
                icon=lifted
                let grow=CABasicAnimation(keyPath:"transform.scale")
                grow.fromValue=1;grow.toValue=1.36;grow.duration=duration
                grow.timingFunction=CAMediaTimingFunction(controlPoints:0.19,0.73,0.25,1)
                lifted.add(grow,forKey:"lift")
                fade(lifted,0.98,0.32)
            }
        }
        CATransaction.commit()
    }
}

extension Session {
    func launch(_ tile:Tile,at url:URL) {
        guard !appLaunch.running,!motion.busy,!grid.modal else {return}
        appLaunch.start(tile,in:grid,motion:motion) { [weak self] in
            guard let self=self else {return}
            self.win.orderOut(nil)
            self.priorApp=nil
        }
        // Deliberately outside the completion block. Do not activate the old
        // frontmost app on the way out, even for an already running target.
        #if CHECKS
        realOpenDidRequest(url)
        #endif
        NSWorkspace.shared.openApplication(at:url,configuration:.init()) { [weak self] _,error in
            guard let error=error else {return}
            DispatchQueue.main.async {
                guard let self=self else {return}
                #if CHECKS
                print("FAIL could not launch test application",error.localizedDescription)
                #else
                self.message("未能打开「\(tile.title)」",error.localizedDescription)
                #endif
                self.rescan()
            }
        }
    }
}
