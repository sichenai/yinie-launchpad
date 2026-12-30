import AppKit
import QuartzCore

// A transparent, non-interactive layer host. Grid keeps search, keyboard focus,
// the wallpaper and hit testing. The only moving part is the pages container.
final class PageCanvas: NSView {
    private let root = CALayer()
    private let clip = CALayer()
    private let rail = CALayer()
    private let dots = CALayer()
    private let selection = CALayer()
    private let images = TileBitmaps()
    private let input = PageSwipe()
    private var expiry: Timer?
    private var ticket = 0
    private var releasedAt: CFTimeInterval = 0
    private var flight: PageSpring?
    private var catchVelocity: CGFloat = 0
    private var catchTime: Double = 0
    private var resizePending=false
    private var mounted: [Int: CALayer] = [:]
    private var cells: [Tile] = []
    private var viewport = CGRect.zero
    private var contentRect = CGRect.zero
    private var screenScale: CGFloat = 1
    private var revision = -1
    private var day = Date.distantPast
    private var group: String?
    private var pitch: CGFloat { viewport.width }
    private var count = 1
    private var current = 0
    private(set) var settling = false
    #if CHECKS
    private(set) var builtPages = 0
    var mountedPages: [Int] { mounted.keys.sorted() }
    var displacement: CGFloat { rail.position.x + CGFloat(current) * pitch }
    var firstCellFrame: CGRect? {
        guard let page=mounted[current], let cell=page.sublayers?.first(where: { $0 !== selection })
        else {return nil}
        return root.convert(cell.bounds,from:cell)
    }
    #endif
    var tracking: Bool { input.tracking }
    var inFlight: Bool { tracking || settling }
    private var owner: Grid? { superview as? Grid }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override init(frame: NSRect) {
        super.init(frame:frame)
        autoresizingMask = [.width, .height]
        root.isGeometryFlipped = true
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        clip.masksToBounds = true
        rail.anchorPoint = .zero
        root.addSublayer(clip)
        clip.addSublayer(rail)
        root.addSublayer(dots)
        selection.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        selection.borderColor = NSColor.white.withAlphaComponent(0.47).cgColor
        selection.borderWidth = 0.8
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { expiry?.invalidate() }

    private func immediate(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }
    private func clearInput() {
        expiry?.invalidate()
        expiry = nil
        catchVelocity=0
        input.reset()
    }
    func stop() {
        clearInput()
        ticket &+= 1
        settling = false
        flight=nil
        immediate {
            rail.removeAnimation(forKey:"slide")
            rail.position = CGPoint(x:-CGFloat(current)*pitch, y:0)
        }
    }
    private func viewportFor(_ g: Grid) -> CGRect {
        g.folder == nil ? g.bounds : g.panel.insetBy(dx:3,dy:3)
    }
    func requestResize() {
        guard !resizePending else {return}
        resizePending=true
        DispatchQueue.main.async { [weak self] in
            guard let self=self else {return}
            self.resizePending=false
            self.resized()
        }
    }
    private func resized() {
        guard let g=owner, viewportFor(g) != viewport || contentRect != g.canvas ||
                screenScale != (g.window?.backingScaleFactor ?? 1) else { return }
        sync()
    }
    // Called on layout/model changes, never from the continuous scroll loop.
    func sync() {
        guard let g=owner else {return}
        stop()
        let shown=g.tiles
        let scale=g.window?.backingScaleFactor ?? 1
        let target=viewportFor(g)
        let now=Calendar.current.startOfDay(for:Date())
        let changed = viewport != target || screenScale != scale || group != g.folder ||
                      revision != g.lib.iconRevision || cells != shown || day != now || contentRect != g.canvas
        if revision != g.lib.iconRevision || screenScale != scale { images.invalidate() }
        revision=g.lib.iconRevision
        viewport=target;screenScale=scale;group=g.folder;cells=shown;day=now;contentRect=g.canvas
        count=max(1,(shown.count+g.capacity-1)/g.capacity)
        current=min(max(0,g.page),count-1)
        immediate {
            if changed {
                for page in mounted.values { page.removeFromSuperlayer() }
                mounted.removeAll()
            }
            // Single-page folders keep their existing cached panel animation.
            isHidden = g.dragging || shown.isEmpty || pitch<=0 || (g.folder != nil && count==1)
            guard !isHidden else {return}
            clip.frame=viewport
            rail.bounds=CGRect(origin:.zero,size:viewport.size)
            rail.position=CGPoint(x:-CGFloat(current)*pitch,y:0)
            ensurePages(g)
            updateDots(g)
            highlight()
        }
    }


    func highlight() {
        guard let g=owner else {return}
        immediate {
            selection.removeFromSuperlayer()
            if !isHidden && g.focusIndex>=0 && g.focusIndex<g.capacity {
                selection.frame=g.frameAt(g.focusIndex).offsetBy(dx:-viewport.minX,dy:-viewport.minY).insetBy(dx:-4,dy:-4)
                selection.cornerRadius=g.side*0.24
                mounted[current]?.insertSublayer(selection,at:0)
            }
        }
    }
    func showNotice(_ visible:Bool) {
        immediate { dots.isHidden=visible }
    }
    private func updateDots(_ g: Grid) {
        dots.isHidden = !g.toast.isEmpty
        dots.sublayers=nil
        guard count>1 else {return}
        dots.frame=g.bounds
        for idx in 0..<count {
            let dot=CALayer()
            let x=g.bounds.midX+(CGFloat(idx)-CGFloat(count-1)/2)*18
            dot.frame=CGRect(x:x-3.5,y:g.dotsY-3.5,width:7,height:7)
            dot.cornerRadius=3.5
            dot.backgroundColor=NSColor.white.withAlphaComponent(idx==current ? 1:0.36).cgColor
            dots.addSublayer(dot)
        }
    }
    private func ensurePages(_ g: Grid, passing start: CGFloat?=nil) {
        let wanted=[current,current+1,current-1].filter { (0..<count).contains($0) }
        for idx in wanted where mounted[idx] == nil { makePage(idx,g) }
        // During a rapid series of re-flicks the rendered position can lag the
        // logical destination by more than a page. Keep the whole visible path
        // until the release completes, then prune to the nearest neighbours.
        let first=Int(floor(-(start ?? rail.position.x)/pitch))
        let last=Int(ceil(-(start ?? rail.position.x)/pitch))
        let passing=min(current,first)...max(current,last)
        for idx in Array(mounted.keys) where !wanted.contains(idx) && !passing.contains(idx) {
            mounted.removeValue(forKey:idx)?.removeFromSuperlayer()
        }
    }
    private func aligned(_ r: CGRect) -> CGRect {
        func snap(_ x: CGFloat) -> CGFloat { (x*screenScale).rounded()/screenScale }
        return CGRect(x:snap(r.minX),y:snap(r.minY),width:snap(r.width),height:snap(r.height))
    }
    private func makePage(_ index:Int,_ g:Grid) {
        #if CHECKS
        builtPages += 1
        #endif
        let page=CALayer()
        page.frame=CGRect(x:CGFloat(index)*pitch,y:0,width:pitch,height:viewport.height)
        mounted[index]=page
        rail.addSublayer(page)
        let start=index*g.capacity
        let cellWidth=g.step, cellHeight=g.pitch
        for (i,tile) in cells.dropFirst(start).prefix(g.capacity).enumerated() {
            let r=aligned(g.frameAt(i).offsetBy(dx:-viewport.minX,dy:-viewport.minY))
            let cell=CALayer()
            cell.frame=r
            cell.contentsScale=screenScale
            page.addSublayer(cell)
            let local=CGRect(origin:.zero,size:r.size)
            if let children=tile.contents {
                let box=local.insetBy(dx:r.width*0.092,dy:r.height*0.092)
                let plate=CALayer()
                plate.frame=box
                plate.cornerRadius=box.width*0.22
                plate.backgroundColor=NSColor.white.withAlphaComponent(0.54).cgColor
                plate.borderWidth=0.8
                plate.borderColor=NSColor.white.withAlphaComponent(0.22).cgColor
                cell.addSublayer(plate)
                let side=box.width*0.236
                for (n,app) in children.prefix(9).enumerated() {
                    let mini=CALayer()
                    let x=box.width*(0.096+CGFloat(n%3)*0.286)
                    let y=box.width*(0.096+CGFloat(n/3)*0.286)
                    mini.frame=aligned(CGRect(x:x,y:y,width:side,height:side))
                    plate.addSublayer(mini)
                    setImage(app,on:mini,in:g,priority:index==current)
                }
            } else if tile.id=="com.apple.iCal" {
                cell.contents=paint(local.size) { g.calendarIcon(local,1) }
            } else {
                setImage(tile,on:cell,in:g,priority:index==current)
            }
            let width=min(cellWidth-7,220)
            let text=CALayer()
            text.frame=aligned(CGRect(x:r.midX-width/2-4,y:r.maxY-3,width:width+8,height:29))
            text.contentsScale=screenScale
            let fontSize=min(13,max(11,cellHeight*0.11))
            text.contents=paint(text.bounds.size) {
                label(tile.title,CGRect(x:4,y:4,width:width,height:21),fontSize)
            }
            page.addSublayer(text)
        }
    }
    private func paint(_ size:CGSize, body:()->Void) -> CGImage? {
        let w=Int((size.width*screenScale).rounded()),h=Int((size.height*screenScale).rounded())
        guard w>0,h>0,let c=CGContext(data:nil,width:w,height:h,bitsPerComponent:8,bytesPerRow:0,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {return nil}
        c.translateBy(x:0,y:CGFloat(h))
        c.scaleBy(x:screenScale,y:-screenScale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current=NSGraphicsContext(cgContext:c,flipped:true)
        body()
        return c.makeImage()
    }
    private func setImage(_ app:Tile,on target:CALayer,in g:Grid,priority:Bool) {
        let pixels=max(1,Int((target.bounds.width*screenScale).rounded()))
        target.contentsScale=screenScale
        if let cached=images.cached(app,pixels:pixels,revision:revision) {
            target.contents=cached
            return
        }
        target.backgroundColor=NSColor.white.withAlphaComponent(0.095).cgColor
        target.cornerRadius=target.bounds.width*0.22
        images.request(app,pixels:pixels,revision:revision,library:g.lib,priority:priority) { [weak target] cg in
            guard let target=target else {return}
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            target.backgroundColor=nil;target.cornerRadius=0
            target.contents=cg
            CATransaction.commit()
        }
    }

    // FolderMotion needs a single still image for its crossfade, never one per swipe.
    func still() -> NSImage? {
        guard !isHidden, let g=owner, bounds.width*bounds.height*screenScale*screenScale<18_000_000,
              let image=paint(bounds.size,body:{ root.render(in:NSGraphicsContext.current!.cgContext) })
        else {return nil}
        return NSImage(cgImage:image,size:g.bounds.size)
    }
    // Prefer the presentation layer's current location. Reconstruct velocity
    // at that location so a retargeted spring doesn't start from a stale tick.
    private var live: PageSpring.Sample {
        guard settling, let flight=flight else {return .init(x:rail.position.x,velocity:0)}
        let elapsed=max(0,CACurrentMediaTime()-releasedAt)
        let state=flight.sample(at:elapsed)
        guard let showing=rail.presentation()?.position.x else {return state}
        if elapsed<0.016 && abs(showing-flight.target)<0.5 && abs(showing-state.x)>10 {
            return state
        }
        let offset=abs(state.velocity)>30 ? Double((showing-state.x)/state.velocity):0
        let aligned=flight.sample(at:elapsed+min(0.02,max(-0.02,offset)))
        return .init(x:showing,velocity:aligned.velocity)
    }
    func acceptTap() -> Bool {
        if tracking {return false}
        guard settling else {return true}
        let state=live
        // An early tap must neither open a different tile nor cut the animation.
        return abs(state.x-rail.position.x)<6 && abs(state.velocity)<200
    }
    func scroll(_ event:NSEvent) {
        handle(dx:event.scrollingDeltaX,dy:event.scrollingDeltaY,time:event.timestamp,phase:event.phase,
               momentum:event.momentumPhase,precise:event.hasPreciseScrollingDeltas)
    }
    func handle(dx:CGFloat,dy:CGFloat,time:Double,phase:NSEvent.Phase,
                momentum:NSEvent.Phase,precise:Bool) {
        guard !isHidden, count>1, let g=owner, !g.dragging, !g.modal, g.active==nil else {return}
        if !momentum.isEmpty {return}
        let wasTracking=input.tracking
        let state=live
        let start = state.x + CGFloat(current)*pitch
        let result=input.feed(dx:dx,dy:dy,time:time,phase:phase,momentum:momentum,precise:precise,
                              page:current,pages:count,width:pitch,startingOffset:start)
        if case .move = result, !wasTracking || phase.contains(.began) {
            catchVelocity=state.velocity
            catchTime=time
        }
        apply(result,in:g,time:time)
    }
    private func watchForLostEnd() {
        let fire=Date(timeIntervalSinceNow:input.idleTimeout+0.05)
        if let expiry=expiry {expiry.fireDate=fire;return}
        let timer=Timer(fire:fire,interval:0,repeats:false) { [weak self] _ in
            guard let self=self,let grid=self.owner else {return}
            self.expiry=nil
            let now=ProcessInfo.processInfo.systemUptime
            self.apply(self.input.expire(time:now),in:grid,time:now)
        }
        expiry=timer
        RunLoop.main.add(timer,forMode:.common)
    }
    private func apply(_ result:SwipeAction,in g:Grid,time:Double) {
        switch result {
        case .none: break
        case .move(let offset):
            if g.folderMotion.running { g.folderMotion.cancel() }
            if g.focusIndex >= 0 {g.focusIndex = -1;highlight()}
            immediate {
                if settling {
                    ticket &+= 1
                    settling=false;flight=nil
                    rail.removeAnimation(forKey:"slide")
                }
                rail.position.x = -CGFloat(current)*pitch+offset
            }
            watchForLostEnd()
        case let .finish(step,speed):
            expiry?.invalidate();expiry=nil
            var v=speed
            // Carry only the same-direction momentum of a quick re-flick.
            // Fingers always control location 1:1; holding or reversing cancels carry.
            if step != 0 && speed*catchVelocity>0 && abs(catchVelocity)>abs(speed) {
                let age=max(0,time-catchTime)
                let blend=CGFloat(0.55*exp(-age/0.055))
                v += blend*(catchVelocity-speed)
            }
            catchVelocity=0
            settle(to:current+step,velocity:v)
        case let .discrete(step):
            settle(to:current+step,velocity:nil)
        }
    }
    func jump(to index:Int) {
        clearInput()
        settle(to:index,velocity:nil)
    }
    private func settle(to index:Int,velocity:CGFloat?) {
        guard let g=owner, !isHidden else {return}
        g.folderMotion.cancel()
        let incoming=live
        let start=incoming.x
        ticket &+= 1
        let id=ticket
        let previous=current
        current=max(0,min(count-1,index))
        g.page=current
        g.focusIndex = -1
        let target = -CGFloat(current)*pitch
        let dist=target-start
        let reduce=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // A distant page-dot jump skips intermediate pages instead of revealing blanks.
        let animate = !reduce && abs(dist)>0.5 && abs(current-previous)<=1
        settling=animate
        flight=nil
        immediate {
            rail.removeAnimation(forKey:"slide")
            selection.removeFromSuperlayer()
            if mounted[current] == nil { makePage(current,g) }
            if current != previous {
                updateDots(g)
                images.prioritize(cells.dropFirst(current*g.capacity).prefix(g.capacity))
            }
            rail.position = CGPoint(x:target,y:0)
            if animate {
                let spring=PageSpring(from:start,to:target,velocity:velocity ?? incoming.velocity,width:pitch)
                flight=spring
                let a=CAKeyframeAnimation(keyPath:"position.x")
                a.values=spring.positions()
                a.calculationMode = .linear
                a.timingFunction=CAMediaTimingFunction(name:.linear)
                a.duration=spring.duration
                releasedAt=CACurrentMediaTime()
                CATransaction.setCompletionBlock { [weak self] in
                    guard let self=self, self.ticket==id, let grid=self.owner else {return}
                    self.settling=false;self.flight=nil
                    self.immediate {self.ensurePages(grid)}
                }
                rail.add(a,forKey:"slide")
            }
        }
        if !animate {
            immediate {ensurePages(g)}
        } else if previous != current {
            // Prepare the next neighbour after submitting the release. A fresh
            // gesture taking over this same page must not cancel its preparation.
            let destination=current
            DispatchQueue.main.async { [weak self] in
                guard let self=self, let grid=self.owner, self.current==destination,
                      !self.isHidden else {return}
                let visible=self.live.x
                let retain=self.settling && self.ticket==id ? start:visible
                self.immediate {self.ensurePages(grid,passing:retain)}
            }
        }
    }
}
