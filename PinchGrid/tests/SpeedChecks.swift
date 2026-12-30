import AppKit

func checkSpeed(_ lib:Library,_ g:Grid,_ require:@escaping (Bool,String)->Void) {
    let seed=lib.layout
    func snapshot() -> Data {
        g.layoutSubtreeIfNeeded()
        // Only compare the launcher surface. The native editor has a live blinking insertion point.
        let rect=NSRect(x:0,y:62,width:g.bounds.width,height:g.bounds.height-62)
        let b=g.bitmapImageRepForCachingDisplay(in:rect)!
        g.cacheDisplay(in:rect,to:b)
        return Data(bytes:b.bitmapData!,count:b.bytesPerRow*b.pixelsHigh)
    }
    g.reset()
    let old=snapshot()
    require(old==snapshot(),"cached homepage is stable")
    let first=seed.tiles[0]
    lib.layout.setHidden(true,for:first.id)
    require(snapshot() != old,"hide invalidates home image")
    lib.layout=seed
    let group=seed.tiles[13].id
    lib.layout.tiles[13].title="重命名"
    require(snapshot() != old,"rename invalidates home image")
    lib.layout=seed
    lib.layout.move(seed.tiles[1].id,to:nil,before:first.id)
    require(snapshot() != old,"reorder invalidates home image")
    lib.layout=seed
    g.showFolder(group)
    require(snapshot() != old,"folder paints independently")
    g.closeFolder()
    let back=snapshot()
    if back != old {print("pixel delta bytes",zip(old,back).filter{$0 != $1}.count)}
    require(back==old,"close folder restores exact grid pixels")
    let revision=lib.iconRevision
    var done=false
    lib.scanInBackground {changed in
        require(!changed && revision==lib.iconRevision,"unchanged scan keeps icons")
        done=true
    }
    func awaitScan(){
        let end=Date(timeIntervalSinceNow:4)
        while !done && Date()<end { RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01)) }
        require(done,"background scan finished")
    }
    awaitScan()
    done=false
    lib.scanInBackground { _ in done=true }
    lib.layout.setHidden(true,for:first.id)
    awaitScan()
    require(lib.layout.hiddenApps.contains(where:{$0.id==first.id}),"concurrent hide survives scan")
    lib.layout=seed
    var p=Pinch()
    func feed(_ size:Double,_ time:Double,_ offset:Double=0)->Int {
        var d=[Int32:CGPoint]()
        for i in 0..<4 { d[Int32(i)]=CGPoint(x:0.5+offset+(i%2==0 ? -size:size),y:0.5+(i<2 ? -size:size)) }
        return p.update(d,time:time)
    }
    require(feed(0.16,0)==0 && feed(0.15,0.03,0.07)==0 && feed(0.148,0.05,0.14)==0,"four-finger swipe with jitter ignored")
    require(feed(0.131,0.07)==1 && feed(0.10,0.09)==0,"early pinch triggers exactly once")
}
