import AppKit

// Keep the drawing inputs independent of the user's current page, search and drag.
struct FolderPage:Equatable {
    static let columns=6, rows=5
    let id:String, title:String, index:Int, count:Int
    let cells:[Tile], size:NSSize, scale:CGFloat, revision:Int
    let day:Date
    init(group:Tile,index:Int,size:NSSize,scale:CGFloat,revision:Int) {
        let children=group.contents ?? []
        let capacity=Self.columns*Self.rows
        self.id=group.id;self.title=group.title;self.index=index
        self.count=max(1,(children.count+capacity-1)/capacity)
        self.cells=Array(children.dropFirst(index*capacity).prefix(capacity))
        self.size=size;self.scale=scale;self.revision=revision
        day=Calendar.current.startOfDay(for:Date())
    }
    static func canvas(in size:NSSize)->NSRect {
        let w=size.width,h=size.height,width=min(w*0.82,h*1.36,1360)
        return NSRect(x:(w-width)/2,y:h*0.145,width:width,height:h*0.71)
    }
    var canvas:NSRect {Self.canvas(in:size)}
    var panel:NSRect {canvas.insetBy(dx:-18,dy:-20)}
    var titleBox:NSRect {NSRect(x:size.width/2-200,y:panel.minY-54,width:400,height:43)}
    var crop:NSRect {panel.insetBy(dx:-6,dy:-60).integral}
    var step:CGFloat {canvas.width/CGFloat(Self.columns)}
    var pitch:CGFloat {canvas.height/CGFloat(Self.rows)}
    func frame(_ i:Int)->NSRect {
        let side=min(128,step*0.64,pitch*0.62)
        let x=canvas.minX+(CGFloat(i%Self.columns)+0.5)*step
        let y=canvas.minY+(CGFloat(i/Self.columns)+0.5)*pitch
        return NSRect(x:x-side/2,y:y-side/2,width:side,height:side)
    }
}

struct FolderPicture {
    let key:FolderPage, image:CGImage
    var cost:Int {image.bytesPerRow*image.height}
    func draw(){
        NSImage(cgImage:image,size:key.crop.size).draw(in:key.crop,from:.zero,operation:.sourceOver,
                        fraction:1,respectFlipped:true,hints:[.interpolation:NSImageInterpolation.none.rawValue])
    }
}

private final class FolderDrawing {
    let key:FolderPage
    let context:CGContext
    var next=0
    init?(_ key:FolderPage,grid:Grid) {
        self.key=key
        let rect=key.crop,scale=key.scale
        let width=Int(rect.width*scale),height=Int(rect.height*scale)
        guard width>0,height>0,width*height<=12_000_000,
              let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,
                                space:CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {return nil}
        context=ctx
        ctx.translateBy(x:0,y:CGFloat(height))
        ctx.scaleBy(x:scale,y:-scale)
        ctx.translateBy(x:-rect.minX,y:-rect.minY)
        ctx.clear(rect)
        paint(grid){grid.drawFolderChrome(key)}
    }
    private func paint(_ grid:Grid,_ body:()->Void){
        NSGraphicsContext.saveGraphicsState()
        defer {NSGraphicsContext.restoreGraphicsState()}
        NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:true)
        NSGraphicsContext.current?.imageInterpolation = .high
        grid.effectiveAppearance.performAsCurrentDrawingAppearance(body)
    }
    func addCell(_ grid:Grid){
        let i=next
        paint(grid){grid.drawCell(key.cells[i],at:key.frame(i),step:key.step,pitch:key.pitch)}
        next+=1
    }
    func snapshot()->FolderPicture? {
        context.makeImage().map{FolderPicture(key:key,image:$0)}
    }
    func finish(_ grid:Grid)->FolderPicture? {
        while next<key.cells.count {addCell(grid)}
        return snapshot()
    }
}

final class FolderCache {
    private let budget=48*1024*1024
    private var recent=[FolderPicture]()
    private var pending=[FolderPage]()
    private var drawing:FolderDrawing?
    private var job:DispatchWorkItem?
    private var wave=0
    private let worker=DispatchQueue(label:"local.pinchgrid.folder-icons",qos:.utility)
    func isReady(_ key:FolderPage)->Bool {recent.contains{$0.key==key}}
    private func store(_ picture:FolderPicture) {
        recent.removeAll{$0.key.id==picture.key.id && $0.key.index==picture.key.index}
        recent.insert(picture,at:0)
        while recent.count>1 && recent.reduce(0,{$0+$1.cost})>budget {recent.removeLast()}
    }
    func picture(for key:FolderPage,grid:Grid)->FolderPicture? {
        if let i=recent.firstIndex(where:{$0.key==key}) {
            let hit=recent.remove(at:i);recent.insert(hit,at:0);return hit
        }
        let builder=drawing?.key==key ? drawing:FolderDrawing(key,grid:grid)
        if drawing===builder {drawing=nil}
        guard let result=builder?.finish(grid) else {return nil}
        store(result)
        return result
    }

    // A tap can beat background prefetch. Begin moving the panel immediately,
    // then replace its contents while the compositor is still animating it.
    func openingPicture(for key:FolderPage,grid:Grid)->FolderPicture? {
        if isReady(key) {return picture(for:key,grid:grid)}
        guard let preview=FolderDrawing(key,grid:grid)?.snapshot() else {return nil}
        prepare(in:grid,priority:key)
        return preview
    }

    // Do icon I/O on a serial worker. Composite a few cells at a time between
    // input events on main, never sharing a mutable bitmap with the worker.
    func prepare(in grid:Grid,priority:FolderPage?=nil) {
        var pages=grid.lib.visibleTiles.filter(\.isGroup).map{grid.folderPage($0,0)}
        recent.removeAll{ picture in
            !pages.contains{ $0.id==picture.key.id && $0.revision==picture.key.revision &&
                $0.size==picture.key.size && $0.scale==picture.key.scale && $0.day==picture.key.day &&
                (picture.key.index != 0 || $0==picture.key) }
        }
        if let priority=priority {
            pages.removeAll{$0.id==priority.id};pages.insert(priority,at:0)
        }
        var remaining=budget
        let candidates=pages.filter { page in
            let bytes=Int(page.crop.width*page.crop.height*page.scale*page.scale*4)
            guard bytes<=remaining else {return false}
            remaining-=bytes
            return true
        }
        let missing=candidates.filter{!isReady($0)}
        if pending==missing && (job != nil || missing.isEmpty) {return}
        wave &+= 1
        let generation=wave
        job?.cancel();job=nil
        pending=missing
        if drawing?.key != missing.first {drawing=nil}
        guard !pending.isEmpty else {return}
        let requests=missing.flatMap(\.cells).compactMap { item -> (String,URL)? in
            guard grid.lib.icons[item.id]==nil, let url=grid.lib.urls[item.id] else {return nil}
            return (item.id,url)
        }
        let ticket=DispatchWorkItem { [weak self,weak grid] in
            guard let self=self,let grid=grid,generation==self.wave else {return}
            self.advance(grid)
        }
        job=ticket
        worker.async { [weak grid] in
            for (id,url) in requests {
                if ticket.isCancelled {break}
                let icon=NSWorkspace.shared.icon(forFile:url.resolvingSymlinksInPath().path)
                DispatchQueue.main.async { [weak grid] in
                    guard !ticket.isCancelled,let grid=grid,grid.lib.urls[id]==url,
                          grid.lib.icons[id]==nil else {return}
                    icon.size=NSSize(width:128,height:128)
                    grid.lib.icons[id]=icon
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline:.now()+(priority==nil ? 0.03:0.001),execute:ticket)
    }
    private func advance(_ grid:Grid){
        while let key=pending.first,isReady(key) {pending.removeFirst();drawing=nil}
        guard let key=pending.first,let ticket=job else {job=nil;drawing=nil;return}
        if grid.dragging || grid.modal || grid.pager?.inFlight == true {
            DispatchQueue.main.asyncAfter(deadline:.now()+0.08,execute:ticket);return
        }
        if drawing==nil {drawing=FolderDrawing(key,grid:grid)}
        let urgent=grid.folder==key.id && grid.page==key.index
        if let builder=drawing {
            let stop=CACurrentMediaTime()+(urgent ? 0.005:0.003)
            while builder.next<key.cells.count && CACurrentMediaTime()<stop {
                let item=key.cells[builder.next]
                if !urgent && grid.lib.icons[item.id]==nil && grid.lib.urls[item.id] != nil {break}
                builder.addCell(grid)
            }
            if builder.next==key.cells.count {
                if let frame=builder.snapshot(){
                    store(frame)
                    if grid.folder==key.id && grid.page==key.index {
                        grid.folderMotion.reveal(frame)
                        grid.needsDisplay=true
                    }
                }
                pending.removeFirst();drawing=nil
            }
        } else {pending.removeFirst()}
        DispatchQueue.main.asyncAfter(deadline:.now()+(urgent ? 0.001:0.003),execute:ticket)
    }
}
