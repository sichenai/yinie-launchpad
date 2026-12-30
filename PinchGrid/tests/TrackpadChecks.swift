import AppKit

func checkTrackpadChanges(_ require:(Bool,String)->Void) {
    func wait(_ seconds:Double) {RunLoop.main.run(until:Date(timeIntervalSinceNow:seconds))}
    func waitFor(_ condition:()->Bool) {
        let end=ProcessInfo.processInfo.systemUptime+3
        while !condition() && ProcessInfo.processInfo.systemUptime<end {wait(0.02)}
    }
    let changes=TrackpadChanges()
    var calls=0
    changes.start {
        calls+=1
        switch calls {
        case 1:return .busy
        case 2:return .retry
        default:return .ready
        }
    }
    require(changes.observing && calls==0,"device arrival and departure armed without initial duplicate")
    changes.schedule();changes.schedule();changes.schedule()
    waitFor {calls==3}
    wait(0.30)
    require(calls==3,"a burst defers a busy gesture, retries an incomplete connection and stops")
    changes.schedule()
    changes.stop()
    changes.start {calls+=1;return .ready}
    wait(0.35)
    require(calls==3,"restarting the observer cancels pending work from the old connection")
    changes.stop()
    guard !CommandLine.arguments.contains("--skip-focus") else {return}

    let touch=Touch.shared
    var busy=true
    touch.gestureInProgress={busy}
    defer {touch.stop();touch.testDeviceLimit=nil;touch.gestureInProgress=nil}
    let total=TrackpadChanges.deviceCount ?? 0
    guard total>0 else {print("No physical trackpad available for connection checks");return}
    // Keep the real devices connected. Only the test process omits one listener.
    touch.testDeviceLimit=total-1
    _=touch.start()
    let partial=touch.connections
    require(partial.observing && partial.count==total-1,"one missing listener is visible even when another board is active")
    touch.testDeviceLimit=nil
    wait(0.35)
    require(touch.connections.revision==partial.revision,"do not rebind in the middle of a gesture")
    busy=false
    waitFor {touch.connections.count==total}
    let full=touch.connections
    print("trackpad listeners at start, after retry, system total",partial.count,full.count,total)
    require(full.count==total && touch.active,"a late trackpad is attached without restarting the app")
    touch.simulateTrackpadChange();touch.simulateTrackpadChange()
    waitFor {touch.connections.revision>full.revision}
    wait(0.35)
    require(touch.connections.revision==full.revision+1 && touch.connections.count==total,
            "rapid reconnection replaces the old handles exactly once even with the same device count")
    touch.simulateTrackpadChange()
    touch.stop()
    wait(0.35)
    require(!touch.active && !touch.connections.observing,"disabling gestures cancels retries and releases the observer")
}
