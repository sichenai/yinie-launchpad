#if OPEN_PROBE
import Foundation

// Built as a separate, one-shot application by check.sh. No GUI or event loop.
@main enum Probe {
    static func main() throws {
        let app=Bundle.main
        let receipt=app.bundleURL.deletingLastPathComponent().appendingPathComponent("receipt.txt")
        let started=ProcessInfo.processInfo.systemUptime
        try "\(app.bundleIdentifier!)\n\(started)".write(to:receipt,atomically:true,encoding:.utf8)
    }
}
#else
import AppKit

private var launchRequests=[URL]()
func realOpenDidRequest(_ url:URL) {launchRequests.append(url)}

// Both Return and click must launch only the one-shot bundle created by check.sh.
struct LaunchProbe {
    let app:URL, id:String, receipt:URL

    init?(_ require:(Bool,String)->Void) {
        let fm=FileManager.default
        guard let path=ProcessInfo.processInfo.environment["PINCHGRID_TEST_PROBE"] else {
            require(false,"missing temporary launch probe");return nil
        }
        let app=URL(fileURLWithPath:path).resolvingSymlinksInPath()
        let directory=app.deletingLastPathComponent()
        let prefix="local.pinchgrid.probe."
        guard app.lastPathComponent=="Probe.app",
              directory.lastPathComponent.hasPrefix("pinchgrid-probe."),
              directory.deletingLastPathComponent().path==fm.temporaryDirectory.resolvingSymlinksInPath().path,
              let bundle=Bundle(url:app),let id=bundle.bundleIdentifier,id.hasPrefix(prefix),
              UUID(uuidString:String(id.dropFirst(prefix.count))) != nil,
              bundle.executableURL?.resolvingSymlinksInPath().path==app.appendingPathComponent("Contents/MacOS/Probe").path
        else {require(false,"invalid launch probe");return nil}
        self.app=app;self.id=id
        receipt=directory.appendingPathComponent("receipt.txt")
        require(!fm.fileExists(atPath:receipt.path),"probe has no stale receipt")
        launchRequests.removeAll()
    }

    func verify(_ s:Session,after request:TimeInterval,_ require:(Bool,String)->Void) {
        func waitFor(_ condition:()->Bool) {
            let limit=ProcessInfo.processInfo.systemUptime+8
            while !condition() && ProcessInfo.processInfo.systemUptime<limit {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
            }
        }
        waitFor { !s.appLaunch.running && !s.win.isVisible && FileManager.default.fileExists(atPath:receipt.path) }
        let parts=(try? String(contentsOf:receipt,encoding:.utf8))?.split(separator:"\n")
        guard let parts=parts,parts.count==2,parts[0]==id,let started=Double(parts[1]),started>=request else {
            require(false,"no matching launch receipt from the temporary probe");return
        }
        require(launchRequests==[app],"one matching probe receipt and no delayed duplicate launch")
        print("Probe receipt",id,"started after ms",Int((started-request)*1000))
        require(!s.appLaunch.running && !s.win.isVisible,"launcher finishes fading after a real launch")
        waitFor { NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty }
        require(NSRunningApplication.runningApplications(withBundleIdentifier:id).isEmpty,"one-shot probe exited")
    }
}

func checkRealOpen(_ s:Session,_ require:@escaping (Bool,String)->Void) {
    guard CommandLine.arguments.contains("--motion-window"),let probe=LaunchProbe(require) else {return}
    let app=probe.app,id=probe.id
    let g=s.grid!,win=s.win!,lib=g.lib
    let saved=lib.layout
    let tile=Tile(id:id,title:"临时启动验证器")
    lib.layout=Layout(tiles:[tile])
    lib.urls[id]=app
    s.lastScan=Date()
    s.show()
    win.displayIfNeeded()
    require(win.isVisible && g.slice==[tile] && lib.urls[id]==app,"only the test probe is clickable")
    let point=g.convert(g.point(0),to:nil)
    let clickTime=ProcessInfo.processInfo.systemUptime
    for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
        let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:clickTime,
            windowNumber:win.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        if type == .leftMouseDown {g.mouseDown(with:event)} else {g.mouseUp(with:event)}
    }
    require(s.appLaunch.running && win.isVisible,"icon click starts animation before the launcher disappears")
    require(launchRequests==[app],"launch request submitted on click without waiting for animation")
    // The first invocation already launched the probe. A repeated click during
    // the fade must not enqueue a second request, even via a direct Grid call.
    g.open(tile)
    require(launchRequests==[app],"duplicate invocation during animation is ignored")
    probe.verify(s,after:clickTime,require)
    lib.layout=saved
    lib.urls[id]=nil;lib.icons[id]=nil
    s.lastScan=Date()
    s.show()
    RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1))
    require(win.isVisible && !win.ignoresMouseEvents && g.slice.first==saved.tiles.first,
            "launcher reopens with the original test layout and input enabled")
    s.hide()
}
#endif
