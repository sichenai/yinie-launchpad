import AppKit

private func box(_ rect:NSRect,_ radius:CGFloat,_ fill:NSColor,_ edge: NSColor?=nil) {
    let path=NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius)
    fill.setFill();path.fill()
    if let edge=edge {edge.setStroke();path.lineWidth=0.8;path.stroke()}
}
private func white(_ a:CGFloat)->NSColor {.white.withAlphaComponent(a)}
private func black(_ a:CGFloat)->NSColor {.black.withAlphaComponent(a)}
func label(_ title:String,_ rect:NSRect,_ size:CGFloat,_ color:NSColor = .white) {
    let style=NSMutableParagraphStyle()
    style.alignment = .center;style.lineBreakMode = .byTruncatingTail
    let shadow=NSShadow();shadow.shadowBlurRadius=3;shadow.shadowColor=black(0.68);shadow.shadowOffset=NSSize(width:0,height:-1)
    (title as NSString).draw(in:rect,withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:.medium),.foregroundColor:color,.paragraphStyle:style,.shadow:shadow])
}
final class LauncherWindow:NSWindow {
    weak var grid:Grid?
    var launching=false
    override var canBecomeKey:Bool {true}
    override func sendEvent(_ e:NSEvent) {
        if launching {
            switch e.type {
            case .keyDown,.leftMouseDown,.leftMouseUp,.rightMouseDown,.rightMouseUp,.scrollWheel: return
            default:break
            }
        }
        if e.type == .scrollWheel, let grid=grid,grid.pager != nil {
            grid.scrollWheel(with:e)
            return
        }
        if e.type == .keyDown,let grid=grid,grid.handle(e) {return}
        super.sendEvent(e)
    }
}
final class Backdrop:NSView {
    override var isFlipped:Bool {true}
    var image:NSImage? {didSet {needsDisplay=true}}
    override func draw(_ dirty:NSRect) {
        if let pic=image {
            let size=pic.size,scale=max(bounds.width/size.width,bounds.height/size.height)
            let w=size.width*scale,h=size.height*scale
            pic.draw(in:NSRect(x:(bounds.width-w)/2,y:(bounds.height-h)/2,width:w,height:h),from:.zero,operation:.copy,fraction:1,respectFlipped:true,hints:nil)
        } else {
            NSGradient(colors:[NSColor(srgbRed:0.08,green:0.20,blue:0.31,alpha:1),NSColor(srgbRed:0.16,green:0.40,blue:0.39,alpha:1),NSColor(srgbRed:0.22,green:0.18,blue:0.33,alpha:1)])?.draw(in:bounds,angle:35)
        }
        black(0.37).setFill();bounds.fill()
    }
}
final class Grid:NSView,NSSearchFieldDelegate {
    override var isFlipped:Bool {true}
    let lib:Library
    let search=NSSearchField()
    weak var backdrop:Backdrop?
    var wallpaper:NSImage? {
        get {backdrop?.image}
        set {backdrop?.image=newValue}
    }
    #if PREVIEW
    private(set) var guide: GestureGuide?
    func setGuide(_ next: GestureGuide?) {
        if let old = guide, window?.firstResponder === old.primary || window?.firstResponder === old.secondary {
            window?.makeFirstResponder(search)
        }
        guide?.removeFromSuperview()
        guide = next
        if let next { addSubview(next) }
        positionSearch()
        pager?.sync()
        needsDisplay = true
    }
    #endif
    private struct HomeKey:Equatable {
        let size:NSSize, scale:CGFloat, notch:CGFloat, top:CGFloat, day:Date
        let tiles:[Tile], revision:Int, page:Int
    }
    private var homeImage:(key:HomeKey,image:NSImage)?
    let folders=FolderCache()
    let folderMotion=FolderMotion()
    var requestScan:(()->Void)?
    var launch:((Tile,URL)->Void)?
    var dismiss:(()->Void)?
    var settings:((NSEvent)->Void)?
    var folder:String?
    var notch:CGFloat=0
    var page=0, homePage=0, focusIndex = -1
    private let pressShade=CALayer()
    var active:Tile?, start=NSPoint.zero, pointer=NSPoint.zero, dragging=false
    private(set) var pager:PageCanvas?
    private var folderBackdrop:CALayer?
    private var backgroundPress=false
    private var swipingBackground=false
    private var dragWheel=DragPageWheel()
    func enablePaging() {
        guard pager == nil else {return}
        let view=PageCanvas(frame:bounds)
        addSubview(view,positioned:.below,relativeTo:search)
        pager=view
        view.sync()
        needsDisplay=true
    }
    var edgeTimer:Timer?,edgeDir=0
    var toast="",toastSerial=0
    private var noticeFrame:NSRect { NSRect(x:bounds.midX-190,y:bounds.maxY-77,width:380,height:38) }
    var results:[Tile]?
    var modal=false
    var tiles:[Tile] {
        if let results=results {return results}
        if let id=folder {return lib.visibleContents(of:id)}
        return lib.visibleTiles
    }
    var cols:Int {folder==nil ? 7 : FolderPage.columns}
    var rows:Int {5}
    var capacity:Int {cols*rows}
    var pages:Int {max(1,(tiles.count+capacity-1)/capacity)}
    var slice:[Tile] { Array(tiles.dropFirst(min(tiles.count,page*capacity)).prefix(capacity)) }
    var canvas:NSRect {
        let w=bounds.width,h=bounds.height
        if folder != nil {
            return FolderPage.canvas(in:bounds.size)
        }
        let width = min(w*0.86,h*1.26)
        var top = max(h*0.055,notch+38)
        #if PREVIEW
        if let guide { top = max(top, guide.frame.maxY+4) }
        #endif
        return NSRect(x:(w-width)/2+min(w*0.016,40),y:top,width:width,height:h*0.919-top)
    }
    var step:CGFloat {canvas.width/CGFloat(cols)}
    var pitch:CGFloat {canvas.height/CGFloat(rows)}
    var side:CGFloat {min(128,step*0.64,pitch*0.62)}
    var panel:NSRect {canvas.insetBy(dx:-18,dy:-20)}
    var titleBox:NSRect {NSRect(x:bounds.midX-200,y:panel.minY-54,width:400,height:43)}
    var gear:NSRect {NSRect(x:search.frame.maxX+10,y:search.frame.midY-15,width:30,height:30)}
    var dotsY:CGFloat {folder==nil ? bounds.height*0.954 : panel.maxY+24}
    func dot(_ index:Int)->NSRect { NSRect(x:bounds.midX+(CGFloat(index)-CGFloat(pages-1)*0.5)*18-3.5,y:dotsY-3.5,width:7,height:7) }
    func point(_ i:Int)->NSPoint {
        NSPoint(x:canvas.minX+(CGFloat(i%cols)+0.5)*step,y:canvas.minY+(CGFloat(i/cols)+0.5)*pitch)
    }
    func frameAt(_ i:Int)->NSRect {
        let p=point(i)
        return NSRect(x:p.x-side/2,y:p.y-side/2,width:side,height:side)
    }
    func hit(_ p:NSPoint)->Int? {
        slice.indices.first { i in
            var rect=frameAt(i).insetBy(dx:-max(5,step*0.08),dy:-4)
            rect.size.height+=22
            return rect.contains(p)
        }
    }
    func closest(_ p:NSPoint)->Int {
        let r=min(rows-1,max(0,Int((p.y-canvas.minY)/pitch)))
        let c=min(cols-1,max(0,Int((p.x-canvas.minX)/step)))
        return r*cols+c
    }
    init(lib:Library,rect:NSRect) {
        self.lib=lib;super.init(frame:rect)
        autoresizingMask=[.width,.height]
        appearance=NSAppearance(named:.darkAqua)
        search.delegate=self;search.placeholderString="搜索";search.focusRingType = .none
        search.sendsSearchStringImmediately=true;search.font = .systemFont(ofSize:14)
        search.controlSize = .regular
        addSubview(search);positionSearch()
    }
    required init?(coder:NSCoder) {fatalError()}
    private func alignSearch() {
        let target=NSRect(x:bounds.midX-125,y:max(notch+5,14,min(24,bounds.height*0.017)),width:250,height:26)
        if search.frame != target {search.frame=target}
        #if PREVIEW
        if let guide {
            let width = min(550, bounds.width - 32)
            let frame = NSRect(x: bounds.midX-width/2, y: search.frame.maxY+9,
                               width: width, height: GestureGuide.height(for: width))
            if guide.frame != frame { guide.frame = frame }
        }
        #endif
    }
    func positionSearch() {
        alignSearch()
        let hidden=folder != nil
        if search.isHidden != hidden {search.isHidden=hidden}
        #if PREVIEW
        if let guide, guide.isHidden != hidden { guide.isHidden = hidden }
        #endif
    }
    // Never change the field editor or rebuild the rail from inside layout().
    override func resizeSubviews(withOldSize oldSize:NSSize) {
        super.resizeSubviews(withOldSize:oldSize)
        alignSearch()
        pager?.requestResize()
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        pager?.requestResize()
    }
    func reset() {
        folderMotion.cancel()
        cancelDrag()
        folder=nil;page=0;homePage=0;results=nil;search.stringValue="";focusIndex = -1;toast=""
        folderBackdrop=nil
        positionSearch();pager?.sync();needsDisplay=true;window?.makeFirstResponder(search)
    }
    func notice(_ s:String) {
        toast=s;pager?.showNotice(!s.isEmpty);toastSerial+=1;let key=toastSerial;needsDisplay=true
        DispatchQueue.main.asyncAfter(deadline:.now()+2.6){[weak self] in
            if let self=self,self.toastSerial==key {self.toast="";self.pager?.showNotice(false);self.needsDisplay=true}
        }
    }
    func controlTextDidChange(_ obj:Notification) {filter()}
    func filter() {
        folderMotion.cancel()
        let q=search.stringValue.trimmingCharacters(in:.whitespacesAndNewlines)
        // A temporary flat view reuses search navigation. No layout edits.
        if q=="*" || q=="＊" {results=lib.visibleApps}
        else {results=q.isEmpty ? nil : lib.matches(q)}
        page=0;focusIndex=(results?.isEmpty==false) ? 0 : -1;pager?.sync();needsDisplay=true
    }
    func calendarIcon(_ rect:NSRect,_ opacity:CGFloat) {
        let r=rect.insetBy(dx:rect.width*0.094,dy:rect.height*0.094)
        let size=r.width
        let c=NSGraphicsContext.current!.cgContext
        c.saveGState()
        c.setAlpha(opacity)
        c.setShadow(offset:CGSize(width:0,height:-1),blur:4,color:black(0.32).cgColor)
        let outline=NSBezierPath(roundedRect:r,xRadius:0.22*size,yRadius:0.22*size)
        NSColor.white.setFill();outline.fill();outline.addClip()
        c.setShadow(offset:.zero,blur:0,color:nil)
        let header=NSRect(x:r.minX,y:r.minY,width:size,height:size*0.31)
        NSGradient(starting:NSColor.systemRed,ending:NSColor(srgbRed:1,green:0.24,blue:0.20,alpha:1))?.draw(in:header,angle:90)
        func center(_ text:String,_ y:CGFloat,_ font:NSFont,_ color:NSColor) {
            let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:color]
            let a=(text as NSString).size(withAttributes:attrs)
            (text as NSString).draw(at:NSPoint(x:r.midX-a.width/2,y:y-a.height/2),withAttributes:attrs)
        }
        let date=Calendar(identifier:.gregorian).dateComponents([.month,.day],from:Date())
        center("\(date.month!)月",header.midY,.systemFont(ofSize:size*0.18,weight:.semibold),.white)
        center(String(date.day!),r.minY+size*0.63,.systemFont(ofSize:size*0.60,weight:.light),.black)
        c.restoreGState()
    }
    func drawTile(_ t:Tile,_ rect:NSRect,_ opacity:CGFloat=1) {
        if let kids=t.contents {
            let r=rect.insetBy(dx:rect.width*0.092,dy:rect.height*0.092)
            box(r,r.width*0.22,white(0.54*opacity),white(0.22*opacity))
            let size=r.width*0.236
            for (n,kid) in kids.prefix(9).enumerated() {
                let a=NSRect(x:r.minX+r.width*0.096+CGFloat(n%3)*r.width*0.286,
                             y:r.minY+r.height*0.096+CGFloat(n/3)*r.height*0.286,width:size,height:size)
                lib.icon(kid).draw(in:a,from:.zero,operation:.sourceOver,fraction:opacity,respectFlipped:true,hints:nil)
            }
        } else {
            if t.id=="com.apple.iCal" {calendarIcon(rect,opacity);return}
            lib.icon(t).draw(in:rect,from:.zero,operation:.sourceOver,fraction:opacity,respectFlipped:true,hints:nil)
        }
    }
    // Store just one clean home page in memory. Search, menus and drag feedback remain live.
    private func renderHome(_ key:HomeKey) -> NSImage? {
        let w=Int((key.size.width*key.scale).rounded()),h=Int((key.size.height*key.scale).rounded())
        guard w>0,h>0,w*h<=18_000_000,
              let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,
                samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,
                bitmapFormat:[.alphaFirst,.thirtyTwoBitLittleEndian],bytesPerRow:0,bitsPerPixel:0),
              let ctx=NSGraphicsContext(bitmapImageRep:bitmap) else {return nil}
        NSGraphicsContext.saveGraphicsState()
        let cg=ctx.cgContext
        cg.translateBy(x:0,y:CGFloat(h))
        cg.scaleBy(x:key.scale,y:-key.scale)
        NSGraphicsContext.current=NSGraphicsContext(cgContext:cg,flipped:true)
        cg.clear(bounds)
        drawContents()
        NSGraphicsContext.restoreGraphicsState()
        bitmap.size=key.size
        let img=NSImage(size:key.size);img.addRepresentation(bitmap)
        return img
    }
    private func homePageImage(renderIfNeeded:Bool=true) -> NSImage? {
        let key=HomeKey(size:bounds.size,scale:window?.backingScaleFactor ?? 1,notch:notch,top:canvas.minY,
                        day:Calendar.current.startOfDay(for:Date()),tiles:lib.layout.tiles,revision:lib.iconRevision,page:page)
        if homeImage?.key != key {
            guard renderIfNeeded else {return nil}
            homeImage=nil
            if let image=renderHome(key) {homeImage=(key,image)}
        }
        return homeImage?.image
    }
    func folderPage(_ group:Tile,_ index:Int) -> FolderPage {
        FolderPage(group:group,index:index,size:bounds.size,scale:window?.backingScaleFactor ?? 1,
                   revision:lib.iconRevision)
    }
    private func currentFolderImage() -> FolderPicture? {
        guard let group=lib.visibleTiles.first(where:{$0.id==folder}) else {return nil}
        let key=folderPage(group,page)
        if let current=folderMotion.displayed,current.key==key {return current}
        return folders.picture(for:key,grid:self)
    }
    override func draw(_ dirty:NSRect) {
        if let pager=pager,!pager.isHidden,!dragging {
            // Only stationary elements belong in the view backing store.
            if let group=lib.layout.group(folder) {
                black(0.333).setFill();bounds.fill()
                box(panel,32,white(0.13),white(0.24));label(group.title,titleBox,25)
            } else {
                drawSettings()
            }
        } else if folder==nil && results==nil && focusIndex<0 && !dragging,let img=homePageImage() {
            img.draw(in:bounds,from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.none.rawValue])
        } else if folder != nil && focusIndex<0 && !dragging,let image=currentFolderImage() {
            black(0.333).setFill();bounds.fill()
            image.draw()
        } else {drawContents()}
        if !toast.isEmpty {
            let r=noticeFrame
            box(r,19,black(0.7));label(toast,r.insetBy(dx:10,dy:9),14)
        }
    }
    func drawCell(_ tile:Tile,at r:NSRect,step:CGFloat,pitch:CGFloat,ghost:Bool=false,selected:Bool=false) {
        if selected {box(r.insetBy(dx:-4,dy:-4),r.width*0.24,white(0.18),white(0.47))}
        drawTile(tile,r,ghost ? 0.25 : 1)
        let width=min(step-7,220)
        label(tile.title,NSRect(x:r.midX-width/2,y:r.maxY+1,width:width,height:21),min(13,max(11,pitch*0.11)),white(ghost ? 0.35:1))
    }
    func drawFolderChrome(_ f:FolderPage) {
        box(f.panel,32,white(0.13),white(0.24))
        label(f.title,f.titleBox,25)
        if f.count>1 {
            for i in 0..<f.count {
                let x=f.panel.midX+(CGFloat(i)-CGFloat(f.count-1)*0.5)*18
                box(NSRect(x:x-3.5,y:f.panel.maxY+20.5,width:7,height:7),3.5,white(i==f.index ? 1:0.36))
            }
        }
    }
    private func drawSettings() {
        box(gear.insetBy(dx:2,dy:2),13,white(0.10),white(0.23))
        for x in [-6,0,6] { box(NSRect(x:gear.midX+CGFloat(x)-1.5,y:gear.midY-1.5,width:3,height:3),1.5,white(0.86)) }
    }
    private func drawContents() {
        if folder != nil {black(0.333).setFill();bounds.fill()}
        if let group=lib.layout.group(folder) {
            box(panel,32,white(0.13),white(0.24));label(group.title,titleBox,25)
        } else {
            drawSettings()
        }
        let shown=slice
        if shown.isEmpty {label(results==nil && !lib.visibleHiddenApps.isEmpty ? "应用已隐藏，可在「⋯」中恢复" : "没有找到应用",NSRect(x:0,y:bounds.midY-15,width:bounds.width,height:32),19,white(0.82))}
        NSGraphicsContext.current?.imageInterpolation = .high
        for (i,tile) in shown.enumerated() {
            drawCell(tile,at:frameAt(i),step:step,pitch:pitch,
                     ghost:dragging && active?.id==tile.id,selected:!dragging && focusIndex==i)
        }
        if pages>1 {for i in 0..<pages {box(dot(i),3.5,white(i==page ? 1:0.36))}}
        if dragging,let held=active {
            if folder != nil && !panel.contains(pointer) {
                label("松开放回主屏幕",titleBox.offsetBy(dx:0,dy:panel.height+100),15)
            } else if canvas.contains(pointer) {
                let i=closest(pointer),r=frameAt(i)
                if willCombine(i) {box(r.insetBy(dx:-5,dy:-5),side*0.24,white(0.22),white(0.72))}
                else {
                    let x=r.midX + (pointer.x>r.midX ? 1 : -1)*step*0.46
                    box(NSRect(x:x-1.5,y:r.minY,width:3,height:r.height),1.5,.white)
                }
            }
            drawTile(held,NSRect(x:pointer.x-side/2,y:pointer.y-side/2,width:side,height:side),0.90)
        }
    }
    func turn(_ by:Int) {
        let target=min(pages-1,max(0,page+by))
        if target != page {
            folderMotion.cancel()
            if let pager=pager,!pager.isHidden,!dragging {
                pager.jump(to:target)
            } else {
                page=target;focusIndex = -1;needsDisplay=true
            }
        }
    }
    override func scrollWheel(with e:NSEvent) {
        guard (window as? LauncherWindow)?.launching != true, !modal, !backgroundPress else {return}
        if dragging {
            if let step=dragWheel.step(e) {
                turn(step)
                // A wheel turn and an edge dwell must not fire together.
                edgeTimer?.fireDate=Date(timeIntervalSinceNow:0.58)
            }
            return
        }
        pager?.scroll(e)
    }
    func showFolder(_ id:String) {
        guard folder==nil,results==nil,let i=lib.visibleTiles.firstIndex(where:{$0.id==id && $0.isGroup}) else {return}
        page=i/capacity
        let group=lib.visibleTiles[i]
        let source=frameAt(i%capacity)
        focusIndex = -1
        homePage=page
        // Never rebuild a whole home page on the critical path of a folder click.
        pager?.stop()
        folderBackdrop=window?.isVisible == true ? pager?.takeHomePage():nil
        let home=folderBackdrop==nil ? homePageImage(renderIfNeeded:false):nil
        folder=id;page=0;window?.makeFirstResponder(nil);positionSearch();pager?.sync();needsDisplay=true
        if window?.isVisible==true,let picture=folders.openingPicture(for:folderPage(group,0),grid:self) {
            folderMotion.run(in:self,source:source,home:home,backdrop:folderBackdrop,picture:picture,opening:true)
        }
    }
    func closeFolder(animated:Bool=true){
        guard let id=folder else {return}
        let picture=animated && window?.isVisible==true ? currentFolderImage():nil
        folder=nil
        let current=lib.visibleTiles.firstIndex(where:{$0.id==id})
        page=current.map{$0/capacity} ?? min(homePage,pages-1)
        focusIndex = -1;positionSearch();pager?.sync();window?.makeFirstResponder(search);needsDisplay=true
        defer {folderBackdrop=nil}
        if let picture=picture,let i=current {
            let home=folderBackdrop==nil ? homePageImage(renderIfNeeded:false):nil
            folderMotion.run(in:self,source:frameAt(i%capacity),home:home,backdrop:folderBackdrop,picture:picture,opening:false)
        } else {folderMotion.cancel()}
    }
    func reconcileInventory() {
        folderMotion.cancel()
        if active != nil {cancelDrag()}
        if folder != nil && tiles.isEmpty {closeFolder(animated:false)}
        if results != nil {filter()}
        page=min(page,pages-1);focusIndex = -1;folderBackdrop=nil;pager?.sync();needsDisplay=true
        folders.prepare(in:self)
    }
    func open(_ t:Tile) {
        if t.isGroup {showFolder(t.id);return}
        guard let url=lib.urls[t.id],Foundation.FileManager.default.fileExists(atPath:url.path) else {requestScan?();notice("应用已不在原位置，正在刷新");return}
        launch?(t,url)
    }
    func back() {
        if dragging {cancelDrag()}
        else if results != nil {search.stringValue="";filter()}
        else if folder != nil {closeFolder()}
        else {dismiss?()}
    }
    func handle(_ e:NSEvent)->Bool {
        if modal || (window?.firstResponder as? NSTextView)?.hasMarkedText()==true {return false}
        #if PREVIEW
        if !e.modifierFlags.contains(.command), let guide, !guide.isHidden,
           let button = window?.firstResponder as? NSButton,
           button === guide.primary || button === guide.secondary {
            if e.keyCode == 36 || e.keyCode == 76 { button.performClick(nil); return true }
            if e.keyCode != 53 { return false }
        }
        #endif
        if e.modifierFlags.contains(.command) {
            switch e.charactersIgnoringModifiers {
            case _ where e.keyCode==123 && results==nil:turn(-1);return true
            case _ where e.keyCode==124 && results==nil:turn(1);return true
            case "z" where results==nil: undoEdit();return true
            case "w":dismiss?();return true
            case "q":NSApp.terminate(nil);return true
            case "v","a","x","c":
                let s=["v":"paste:","a":"selectAll:","x":"cut:","c":"copy:"][e.charactersIgnoringModifiers!]!
                return NSApp.sendAction(NSSelectorFromString(s),to:nil,from:self)
            default:return false
            }
        }
        switch e.keyCode {
        case 53:back();return true
        case 36,76:
            guard !dragging, !backgroundPress, pager?.acceptTap() != false else {return true}
            if !slice.isEmpty {open(slice[min(slice.count-1,max(0,focusIndex))])}
            return true
        case 121:turn(1);return true
        case 116:turn(-1);return true
        case 123,124,125,126:
            if e.keyCode<125 && results != nil {return false}
            let jump=[123: -1,124:1,125:cols,126: -cols][Int(e.keyCode)]!
            if focusIndex<0 {focusIndex=0}
            else if focusIndex+jump>=slice.count && page<pages-1 {turn(1);focusIndex=0}
            else if focusIndex+jump<0 && page>0 {turn(-1);focusIndex=slice.count-1}
            else {focusIndex=max(0,min(slice.count-1,focusIndex+jump))}
            pager?.highlight();needsDisplay=true;return true
        default:
            if folder != nil,let text=e.characters,!text.isEmpty,text.unicodeScalars.allSatisfy({!CharacterSet.controlCharacters.contains($0)}) {closeFolder()}
            return false
        }
    }
    private func allowPointerDown() -> Bool {
        // A fresh press can abandon a swipe whose end event was lost.
        // Always consume that first press without activating a moving tile.
        if pager?.tracking == true {pager?.stop();return false}
        return pager?.acceptTap() != false
    }
    override func mouseDown(with e:NSEvent) {
        guard allowPointerDown() else {return}
        start=convert(e.locationInWindow,from:nil);pointer=start
        if folder==nil && gear.contains(start) {settings?(e);return}
        if !toast.isEmpty && noticeFrame.contains(start) {return}
        if toast.isEmpty,pages>1,let n=(0..<pages).first(where:{dot($0).insetBy(dx:-5,dy:-7).contains(start)}) {turn(n-page);return}
        if folderMotion.running && folder != nil && !panel.contains(start) {back();return}
        folderMotion.cancel()
        if let key=folder,titleBox.contains(start) {rename(key);return}
        if let i=hit(start) {
            active=slice[i]
            // A press should not invalidate an entire page of already rendered icons.
            if focusIndex >= 0 {focusIndex = -1;pager?.highlight();needsDisplay=true}
            if active?.isGroup==false,let host=superview {
                let frame=frameAt(i).insetBy(dx:side*0.094,dy:side*0.094)
                CATransaction.begin();CATransaction.setDisableActions(true)
                pressShade.frame=host.convert(frame,from:self)
                pressShade.cornerRadius=frame.width*0.22
                pressShade.cornerCurve = .continuous
                pressShade.backgroundColor=black(0.16).cgColor
                pressShade.zPosition=2
                host.layer?.addSublayer(pressShade)
                CATransaction.commit()
            }
        } else if pager?.isHidden==false && pages>1 && (folder==nil || panel.contains(start)) {
            backgroundPress=true
        } else if folder==nil || !panel.contains(start) {back()}
    }
    override func mouseDragged(with e:NSEvent) {
        if backgroundPress {
            let next=convert(e.locationInWindow,from:nil)
            if !swipingBackground && abs(next.x-start.x)<5 {return}
            pager?.handle(dx:next.x-pointer.x,dy:0,time:e.timestamp,
                          phase:swipingBackground ? .changed:.began,momentum:[],precise:true)
            pointer=next;swipingBackground=true
            return
        }
        guard active != nil,results==nil else {return}
        pointer=convert(e.locationInWindow,from:nil)
        if !dragging && hypot(pointer.x-start.x,pointer.y-start.y)>6 {
            dragging=true;dragWheel=DragPageWheel()
            pager?.stop();pager?.isHidden=true;pressShade.removeFromSuperlayer()
        }
        let dir=pointer.x<34 ? -1 : (pointer.x>bounds.width-34 ? 1 : 0)
        if dir != edgeDir {
            edgeTimer?.invalidate();edgeDir=dir
            if dir != 0 {
                let timer=Timer(timeInterval:0.58,repeats:true){[weak self] _ in self?.turn(dir)}
                RunLoop.main.add(timer,forMode:.common);edgeTimer=timer
            }
        }
        needsDisplay=true
    }
    func willCombine(_ i:Int)->Bool {
        guard folder==nil,let held=active,!held.isGroup,i<slice.count,slice[i].id != held.id else {return false}
        let r=frameAt(i)
        return r.insetBy(dx:side*0.22,dy:side*0.22).contains(pointer)
    }
    func cancelDrag() {
        pressShade.removeFromSuperlayer()
        if backgroundPress {backgroundPress=false;swipingBackground=false;pager?.stop()}
        if dragging {dragging=false;pager?.sync();needsDisplay=true}
        active=nil;edgeTimer?.invalidate();edgeTimer=nil;edgeDir=0
    }
    override func mouseUp(with e:NSEvent) {
        if backgroundPress {
            backgroundPress=false
            if swipingBackground {
                swipingBackground=false
                pager?.handle(dx:0,dy:0,time:e.timestamp,phase:.ended,momentum:[],precise:true)
            } else if folder==nil {back()}
            return
        }
        guard let t=active else {return}
        pressShade.removeFromSuperlayer()
        defer {cancelDrag()}
        pointer=convert(e.locationInWindow,from:nil)
        if !dragging {if let i=hit(pointer),slice[i].id==t.id {open(t)};return}
        if folder != nil && !panel.contains(pointer) {moveOut(t);return}
        guard canvas.contains(pointer) else {return}
        let i=closest(pointer),merge=willCombine(i)
        if i<slice.count && slice[i].id==t.id {return}
        let idx=min(i+(!merge && pointer.x>point(i).x ? 1:0),slice.count)+page*capacity
        let target=idx<tiles.count ? tiles[idx].id:nil
        let dest=folder
        change {$0.move(t.id,to:dest,before:target,combine:merge)}
    }
    func change(_ fn:(inout Layout)->Void) {
        var next=lib.layout;fn(&next)
        guard next != lib.layout,next.valid() else {return}
        lib.remember();lib.layout=next;changed()
    }
    func changed() {
        folderMotion.cancel()
        if folder != nil && tiles.isEmpty {closeFolder(animated:false)}
        if results != nil {filter()}
        page=min(page,pages-1);focusIndex = -1;folderBackdrop=nil;lib.save();pager?.sync();needsDisplay=true;folders.prepare(in:self)
        if lib.writeError != nil {notice("布局保存失败，请从菜单导出备份")}
    }
    func undoEdit(){
        if lib.undo() {reset();changed();notice("已撤销")}
        else {notice("没有可撤销的操作")}
    }
    func moveOut(_ t:Tile) { change {$0.move(t.id,to:nil)};notice("已移到主屏幕末尾") }
    func rename(_ key:String) {
        guard let group=lib.layout.group(key) else {return}
        modal=true;defer {modal=false}
        let alert=NSAlert();alert.messageText="文件夹名称"
        let field=NSTextField(frame:NSRect(x:0,y:0,width:280,height:26));field.stringValue=group.title
        alert.accessoryView=field;alert.addButton(withTitle:"完成");alert.addButton(withTitle:"取消")
        alert.window.level = .popUpMenu;alert.window.initialFirstResponder=field
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        let name=String(field.stringValue.trimmingCharacters(in:.whitespacesAndNewlines).prefix(50))
        if !name.isEmpty {change { l in if let i=l.tiles.firstIndex(where:{$0.id==key}) {l.tiles[i].title=name} }}
    }
    override func rightMouseDown(with e:NSEvent) {
        guard allowPointerDown() else {return}
        folderMotion.cancel()
        let p=convert(e.locationInWindow,from:nil)
        guard let i=hit(p) else {settings?(e);return}
        let menu=contextMenu(for:slice[i])
        modal=true;defer {modal=false}
        NSMenu.popUpContextMenu(menu,with:e,for:self)
    }
    func contextMenu(for t:Tile)->NSMenu {
        let menu=NSMenu()
        func option(_ name:String,_ code:String,_ dest:NSMenu) {
            let item=dest.addItem(withTitle:name,action:#selector(context(_:)),keyEquivalent:"")
            item.target=self;item.representedObject=[t.id,code]
        }
        if t.isGroup {
            option("重命名","rename",menu);option("解散文件夹，保留应用","ungroup",menu)
        } else {
            option("在访达中显示","reveal",menu)
            if results==nil {
                if folder != nil {option("移回主屏幕","out",menu)}
                let sub=NSMenu()
                for g in lib.visibleTiles where g.isGroup && g.id != folder {option(g.title,g.id,sub)}
                if !sub.items.isEmpty {menu.setSubmenu(sub,for:menu.addItem(withTitle:"移到文件夹",action:nil,keyEquivalent:""))}
            }
            menu.addItem(.separator())
            option("隐藏 App","hide",menu)
            menu.items.last?.image=NSImage(systemSymbolName:"eye.slash",accessibilityDescription:nil)
            #if PERSONAL
            menu.addItem(.separator())
            do {
                _=try lib.uninstallTarget(t.id)
                option("卸载 App…","uninstall",menu)
                menu.items.last?.image=NSImage(systemSymbolName:"trash",accessibilityDescription:nil)
            } catch {
                let message=(error as? UninstallIssue)?.label ?? "无法卸载此 App"
                let item=menu.addItem(withTitle:message,action:nil,keyEquivalent:"")
                item.toolTip=error.localizedDescription
            }
            #endif
        }
        return menu
    }
    @objc func context(_ item:NSMenuItem){
        guard let parts=item.representedObject as? [String] else {return}
        let key=parts[0]
        switch parts[1] {
        case "hide":setHidden(true,for:key)
        #if PERSONAL
        case "uninstall":confirmUninstall(key)
        #endif
        case "rename":rename(key)
        case "ungroup":change{$0.ungroup(key)}
        case "reveal":if let url=lib.urls[key] {dismiss?();NSWorkspace.shared.activateFileViewerSelecting([url])}
        case "out":if let t=tiles.first(where:{$0.id==key}) {moveOut(t)}
        default:change{$0.move(key,to:parts[1])}
        }
    }
}
