import AppKit

struct GestureFrame {
    enum Phase { case began, moved, ended }
    let phase:Phase
    let opening:Bool
    let travel:CGFloat
    let commit:Bool
    var visibility:CGFloat {opening ? travel:1-travel}
}

// Measure the mean radius of the contacts, so a swipe doesn't look like a pinch.
struct Pinch {
    private var baseline:CGFloat=0, began=0.0, last=0.0, fired=false
    private var prior=[Int32:CGPoint]()
    private var priorRadius:CGFloat=0, delta:CGFloat=0
    private var motion:GestureFrame?
    private static let minimumOpenTime=0.024
    private var quickOpen=QuickOpen.inactive
    private var openingThreshold:CGFloat {max(0.045,baseline*0.165)}
    private var released=false
    private(set) var event:GestureFrame?

    // The approach and the small release movement are two separate intervals.
    // A held pinch must not keep renewing the allowance or re-arm after reversal.
    private enum QuickOpen {
        case inactive, approaching(until:Double), reached(until:Double)
        static let interval=0.150

        mutating func track(_ distance:CGFloat,threshold:CGFloat,time:Double) {
            switch self {
            case .approaching(let until) where distance>threshold:
                self = time<=until ? .reached(until:time+Self.interval) : .inactive
            case .reached where distance<threshold*0.5:
                self = .inactive
            default:break
            }
        }
        func acceptsLift(at time:Double)->Bool {
            if case .reached(let until)=self {return time<=until}
            return false
        }
    }

    private static func radius(_ points:[Int32:CGPoint])->CGFloat {
        let count=CGFloat(points.count)
        let center=CGPoint(x:points.values.reduce(0){$0+$1.x}/count,
                           y:points.values.reduce(0){$0+$1.y}/count)
        return points.values.reduce(CGFloat(0)){$0+hypot(($1.x-center.x)*1.52,$1.y-center.y)}/count
    }

    // Keep the original one-shot trigger for users who turn off tracking.
    @discardableResult mutating func update(_ points:[Int32:CGPoint],time:Double)->Int {
        event=nil
        let previous=last
        last=time
        let validCount=(4...5).contains(points.count)
        let sameContacts=validCount && points.keys == prior.keys
        // A fifth finger can land or lift during a pinch. Compare exactly the
        // same fingers across this boundary, even if the hand moved meanwhile.
        let shared=validCount && !sameContacts ? prior.filter {points[$0.key] != nil} : [:]
        if let frame=motion, !sameContacts && shared.count<4 {
            // A fast peak may precede 24 ms. Require a real contact sample at
            // or after that age, so waiting to lift a single spike cannot confirm it.
            let rebound=frame.opening && previous-began>=Self.minimumOpenTime && quickOpen.acceptsLift(at:time)
            event=GestureFrame(phase:.ended,opening:frame.opening,travel:frame.travel,
                               commit:points.count<4 && (frame.commit || rebound))
            motion=nil;prior=[:];released=points.count>=2
            fired=false
            return 0
        }
        if points.count<2 || (motion==nil && time-previous>0.28) {
            released=false;prior=[:];fired=false
        }
        guard validCount,!released else {prior=[:];return 0}
        let radius=Self.radius(points)
        defer { prior=points;priorRadius=radius }
        if prior.isEmpty || (!sameContacts && shared.count<4) {
            began=time;baseline=radius;delta=0
            return 0
        }
        if sameContacts {
            delta += priorRadius-radius
        } else {
            let current=points.filter {shared[$0.key] != nil}
            delta += Self.radius(shared)-Self.radius(current)
        }
        let opening=motion?.opening ?? (delta>0)
        let distance=opening ? delta : -delta
        let threshold=opening ? openingThreshold:max(0.054,baseline*0.21)
        let deadZone=threshold*0.43
        guard motion != nil || (time-began>=0.016 && distance>deadZone) else {return 0}
        if motion==nil {quickOpen=opening ? .approaching(until:time+QuickOpen.interval) : .inactive}
        quickOpen.track(distance,threshold:threshold,time:time)
        let raw=min(1,max(0,(distance-deadZone)/(threshold*1.52)))
        // Filter stationary jitter without accumulating lag on fast movements.
        let previousTravel=motion?.travel ?? 0
        let travel=abs(raw-previousTravel)<0.007 && raw>0 && raw<1 ? previousTravel:raw
        let commit=distance>threshold && time-began >= (opening ? Self.minimumOpenTime:0.032)
        let frame=GestureFrame(phase:motion==nil ? .began:.moved,opening:opening,travel:travel,commit:commit)
        motion=frame;event=frame
        guard !fired,commit else {return 0}
        fired=true
        return opening ? 1 : -1
    }
}

private typealias Device=UnsafeMutableRawPointer
private typealias Callback = @convention(c) (Device?,UnsafeRawPointer?,Int32,Double,Int32)->Int32
private typealias Registration = @convention(c) (Device,Callback)->Void
private typealias Start = @convention(c) (Device,Int32)->Int32
private typealias Stop = @convention(c) (Device)->Int32
private typealias List = @convention(c) ()->Unmanaged<CFArray>?
private typealias Running = @convention(c) (Device)->Bool

private let processFrame:Callback = { device,data,count,stamp,_ in
    guard let device=device,count >= 0,count<=16 else {return 0}
    var points=[Int32:CGPoint]()
    if count>=2,let raw=data {
        for i in 0..<Int(count) {
            let p=raw.advanced(by:i*96)
            let phase=p.loadUnaligned(fromByteOffset:20,as:Int32.self)
            guard phase==3 || phase==4 else {continue}
            let x=p.loadUnaligned(fromByteOffset:32,as:Float.self)
            let y=p.loadUnaligned(fromByteOffset:36,as:Float.self)
            guard (-0.05...1.05).contains(x),(-0.05...1.05).contains(y) else {return 0}
            points[p.loadUnaligned(fromByteOffset:16,as:Int32.self)]=CGPoint(x:CGFloat(x),y:CGFloat(y))
        }
    }
    Touch.shared.receive(UInt(bitPattern:device),points:points,time:ProcessInfo.processInfo.systemUptime)
    return 0
}
final class Touch {
    static let shared=Touch()
    private let lock=NSLock()
    private var states=[UInt:Pinch]()
    private var generation=0
    private var devices=[Device]()
    private var list:CFArray?
    private let changes=TrackpadChanges()
    private let handle=dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport",RTLD_NOW)
    var action:((UInt,GestureFrame,Int)->Void)?
    var gestureInProgress:(()->Bool)?
    var active:Bool {!devices.isEmpty}
    #if CHECKS
    var testDeviceLimit:Int?
    var connections:(count:Int,revision:Int,observing:Bool) {(devices.count,generation,changes.observing)}
    func simulateTrackpadChange() {changes.schedule()}
    #endif
    fileprivate func receive(_ key:UInt,points:[Int32:CGPoint],time:Double) {
        lock.lock()
        guard let result=states[key]?.update(points,time:time) else {lock.unlock();return}
        let frame=states[key]?.event
        let token=generation
        lock.unlock()
        if let frame=frame {
            // A queued frame from an old connection must not start a new preview.
            DispatchQueue.main.async {if self.generation==token {self.action?(key,frame,result)}}
        }
    }
    private func symbol<T>(_ name:String,_ type:T.Type)->T? {
        guard let h=handle,let s=dlsym(h,name) else {return nil}
        return unsafeBitCast(s,to:type)
    }
    func start() -> Bool {
        changes.start { [weak self] in
            guard let self=self else {return .ready}
            if self.gestureInProgress?()==true {return .busy}
            return self.reconnect() ? .ready : .retry
        }
        if !reconnect() {changes.schedule()}
        return active
    }
    private func reconnect() -> Bool {
        guard let create=symbol("MTDeviceCreateList",List.self),
            let register=symbol("MTRegisterContactFrameCallback",Registration.self),
            let run=symbol("MTDeviceStart",Start.self),
            let unregister=symbol("MTUnregisterContactFrameCallback",Registration.self),
            symbol("MTDeviceStop",Stop.self) != nil,
            let array=create()?.takeRetainedValue() else {return false}
        // Every new list can contain different handles even for the same board.
        // Keep the old list alive until all of its callbacks have been removed.
        disconnect()
        list=array
        let running=symbol("MTDeviceIsRunning",Running.self)
        for i in 0..<CFArrayGetCount(array) {
            #if CHECKS
            if let limit=testDeviceLimit,i>=limit {break}
            #endif
            guard let device=Device(mutating:CFArrayGetValueAtIndex(array,i)) else {continue}
            register(device,processFrame)
            _=run(device,0)
            if running?(device)==false {unregister(device,processFrame)}
            else {devices.append(device)}
        }
        lock.lock()
        for device in devices {states[UInt(bitPattern:device)]=Pinch()}
        lock.unlock()
        let expected=TrackpadChanges.deviceCount ?? CFArrayGetCount(array)
        return devices.count==CFArrayGetCount(array) && devices.count==expected
    }
    func stop() {
        changes.stop()
        disconnect()
    }
    private func disconnect() {
        lock.lock();states.removeAll();generation &+= 1;lock.unlock()
        if let unregister=symbol("MTUnregisterContactFrameCallback",Registration.self),let end=symbol("MTDeviceStop",Stop.self) {
            for d in devices {unregister(d,processFrame);_=end(d)}
        }
        devices=[];list=nil
    }
}
