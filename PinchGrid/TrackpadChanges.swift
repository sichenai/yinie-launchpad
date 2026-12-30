import Foundation
import IOKit

// Watch the device, not its user clients: opening our own connection must not
// trigger another refresh. Registration, callbacks and teardown run on main.
final class TrackpadChanges {
    enum Result { case ready, busy, retry }
    private var port:IONotificationPortRef?
    private var iterators=[io_iterator_t]()
    private var pending:DispatchWorkItem?
    private var refresh:(()->Result)?
    private static let service="AppleMultitouchDevice"
    private static let delays=[0.25,0.6,1.5,3.0]
    var observing:Bool {iterators.count==2}

    // IOKit only arms (and re-arms) the notification after the iterator is empty.
    private static func drain(_ iterator:io_iterator_t)->Int {
        var count=0
        while true {
            let service=IOIteratorNext(iterator)
            guard service != 0 else {return count}
            IOObjectRelease(service)
            count+=1
        }
    }
    static var deviceCount:Int? {
        var iterator:io_iterator_t=0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching(service),&iterator)==KERN_SUCCESS else {return nil}
        defer {IOObjectRelease(iterator)}
        return drain(iterator)
    }
    func start(_ refresh:@escaping ()->Result) {
        stop()
        self.refresh=refresh
        guard let port=IONotificationPortCreate(kIOMainPortDefault) else {return}
        self.port=port
        IONotificationPortSetDispatchQueue(port,.main)
        for event in [kIOFirstMatchNotification,kIOTerminatedNotification] {
            var iterator:io_iterator_t=0
            let result=IOServiceAddMatchingNotification(port,event,IOServiceMatching(Self.service),{ context,iterator in
                guard let context=context,TrackpadChanges.drain(iterator)>0 else {return}
                Unmanaged<TrackpadChanges>.fromOpaque(context).takeUnretainedValue().schedule()
            },Unmanaged.passUnretained(self).toOpaque(),&iterator)
            if result==KERN_SUCCESS {
                iterators.append(iterator)
                _=Self.drain(iterator)
            }
        }
    }
    // Bluetooth may publish a device before MultitouchSupport can open it.
    // Coalesce bursts, leave a gesture in progress alone, and bound retries.
    func schedule(_ attempt:Int=0) {
        guard refresh != nil else {return}
        pending?.cancel()
        let work=DispatchWorkItem { [weak self] in
            guard let self=self,let refresh=self.refresh else {return}
            self.pending=nil
            switch refresh() {
            case .ready:break
            case .busy:self.schedule(attempt)
            case .retry:
                if attempt+1<Self.delays.count {self.schedule(attempt+1)}
            }
        }
        pending=work
        DispatchQueue.main.asyncAfter(deadline:.now()+Self.delays[attempt],execute:work)
    }
    func stop() {
        pending?.cancel();pending=nil;refresh=nil
        for iterator in iterators {IOObjectRelease(iterator)}
        iterators=[]
        if let port=port {IONotificationPortDestroy(port);self.port=nil}
    }
    deinit {stop()}
}
