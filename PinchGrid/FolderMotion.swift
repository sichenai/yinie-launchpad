import AppKit

// A transient layer stack lives inside LaunchMotion's stage so the whole panel
// can still follow the trackpad. Neither the wallpaper nor the grid is redrawn
// on every frame. The live grid resumes when the animation ends.
final class FolderMotion {
    static let openTime=0.28, closeTime=0.23
    private weak var live:CALayer?
    private weak var view:Grid?
    private var overlay:CALayer?
    private var sheet:CALayer?
    private var homeLayer:CALayer?
    private var shade:CALayer?
    private(set) var displayed:FolderPicture?
    private var currentID:String? {displayed?.key.id}
    func reveal(_ frame:FolderPicture) {
        guard let sheet=sheet,displayed?.key==frame.key else {return}
        displayed=frame
        CATransaction.begin();CATransaction.setDisableActions(true)
        let fade=CATransition();fade.type = .fade;fade.duration=0.09
        sheet.add(fade,forKey:"revealCells")
        sheet.contents=frame.image
        CATransaction.commit()
    }
    private var generation=0
    var running:Bool {overlay != nil}
    private(set) var sourceRect=CGRect.zero
    private(set) var panelRect=CGRect.zero
    private(set) var duration=0.0
    var currentPanelFrame:CGRect? {sheet?.presentation()?.frame ?? sheet?.frame}

    func cancel() {
        guard let overlay=overlay else {return}
        generation &+= 1
        CATransaction.begin();CATransaction.setDisableActions(true)
        overlay.removeFromSuperlayer()
        live?.opacity=1
        if let view=view,let key=displayed?.key,view.folder==key.id,!view.folders.isReady(key) {
            view.needsDisplay=true
        }
        CATransaction.commit()
        self.overlay=nil;sheet=nil;homeLayer=nil;shade=nil;live=nil;displayed=nil
    }

    func run(in grid:Grid,source:CGRect,home:NSImage?,backdrop:CALayer?,picture:FolderPicture,opening:Bool) {
        guard let parent=grid.superview,let host=parent.layer,let gridLayer=grid.layer else {cancel();return}
        let homeCG=home?.cgImage(forProposedRect:nil,context:nil,hints:nil)
        view=grid
        let key=picture.key
        // Reverse from where the panel is actually being displayed on quick Esc/reopen.
        let reversing=running && currentID==key.id
        let previous=reversing ? sheet?.presentation():nil
        let origin=previous?.position
        let size=previous?.transform.m11
        let previousAlpha=previous?.opacity
        let homeAlpha=reversing ? homeLayer?.presentation()?.opacity:nil
        let shadeAlpha=reversing ? shade?.presentation()?.opacity:nil
        cancel()

        let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target=parent.convert(key.crop,from:grid)
        let icon=parent.convert(source.insetBy(dx:source.width*0.092,dy:source.width*0.092),from:grid)
        let full=CGPoint(x:target.midX,y:target.midY)
        let small=CGPoint(x:icon.midX,y:icon.midY)
        let ratio=min(1,icon.width/key.panel.width)
        let startScale:CGFloat=reduced ? 1:(size ?? (opening ? ratio:1))
        let endScale:CGFloat=reduced || opening ? 1:ratio
        let start=origin ?? (opening && !reduced ? small:full)
        let end=opening || reduced ? full:small
        let travel=previous==nil ? 1.0 : max(0.35,min(1.0,Double(abs(startScale-endScale)/max(0.01,1-ratio))))
        let time=reduced ? 0.12 : (opening ? Self.openTime:Self.closeTime)*travel
        duration=time;sourceRect=icon;panelRect=target
        generation &+= 1
        let token=generation
        let stack=CALayer(),base=CALayer(),veil=CALayer(),panel=CALayer()
        live=gridLayer;overlay=stack;sheet=panel;homeLayer=base;shade=veil;displayed=picture

        CATransaction.begin();CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in
            guard let self=self,self.generation==token else {return}
            self.cancel()
        }
        stack.frame=host.bounds;stack.masksToBounds=true;stack.zPosition=10
        base.frame=stack.bounds;base.contents=homeCG
        if let backdrop=backdrop, backdrop.bounds.size==base.bounds.size {
            base.addSublayer(backdrop)
        }
        veil.frame=stack.bounds;veil.backgroundColor=NSColor.black.withAlphaComponent(0.333).cgColor
        panel.bounds=CGRect(origin:.zero,size:target.size)
        panel.position=end;panel.contents=picture.image
        panel.transform=CATransform3DMakeScale(endScale,endScale,1)
        panel.minificationFilter = .trilinear
        base.opacity=opening ? 0:1
        veil.opacity=opening ? 1:0
        panel.opacity=opening ? 1:0
        stack.addSublayer(base);stack.addSublayer(veil);stack.addSublayer(panel)
        host.addSublayer(stack);gridLayer.opacity=0
        func animate(_ layer:CALayer,_ path:String,_ from:Any,_ to:Any,_ curve:CAMediaTimingFunction) {
            let a=CABasicAnimation(keyPath:path)
            a.fromValue=from;a.toValue=to;a.duration=time;a.timingFunction=curve
            layer.add(a,forKey:path)
        }
        let zoom=opening ? LauncherEasing.expand
                         : CAMediaTimingFunction(controlPoints:0.28,0,0.28,1)
        let fade=CAMediaTimingFunction(name:.easeInEaseOut)
        animate(panel,"position",NSValue(point:start),NSValue(point:end),zoom)
        animate(panel,"transform.scale",startScale,endScale,zoom)
        animate(panel,"opacity",previousAlpha ?? (opening ? 0:1),panel.opacity,
                CAMediaTimingFunction(name:opening ? .easeOut:.easeIn))
        animate(veil,"opacity",shadeAlpha ?? (opening ? 0:1),veil.opacity,fade)
        animate(base,"opacity",homeAlpha ?? (opening ? 1:0),base.opacity,fade)
        CATransaction.commit()
    }
}
