import AppKit

enum SwipeAction {
    case none
    case move(CGFloat)
    case finish(step:Int, velocity:CGFloat)
    case discrete(Int)
}

/// Positions and velocities are in screen points. Negative travel reveals the next page.
final class PageSwipe {
    private enum Axis { case undecided, horizontal, vertical, consumed }
    private var axis=Axis.undecided
    var tracking:Bool {axis == .horizontal}
    let idleTimeout:TimeInterval=2.4
    private var lastEvent = -Double.infinity
    private var pendingX:CGFloat=0, pendingY:CGFloat=0
    private var width:CGFloat=1, origin:CGFloat=0, position:CGFloat=0
    private var page=0, pages=0
    private var samples=[(time:Double,x:CGFloat)]()
    private let velocityWindow=0.050

    private var lastWheel = -Double.infinity
    private var wheelSum:CGFloat=0
    private var wheelConsumed=false

    func reset() {
        clearTouch()
        lastWheel = -.infinity
        wheelSum=0
        wheelConsumed=false
    }

    private func clearTouch() {
        axis = .undecided
        pendingX=0;pendingY=0
        samples.removeAll(keepingCapacity:true)
        lastEvent = -.infinity
    }

    func feed(dx:CGFloat,dy:CGFloat,time:Double,phase:NSEvent.Phase,momentum:NSEvent.Phase,
              precise:Bool,page:Int,pages:Int,width:CGFloat,startingOffset:CGFloat)->SwipeAction {
        guard momentum.isEmpty else {return .none}
        guard width>0, page>=0, page<pages, !phase.contains(.cancelled) else {
            let active=tracking
            clearTouch()
            return active ? .finish(step:0,velocity:0):.none
        }
        if !precise || phase.isEmpty {
            guard !tracking else {return .none}
            return wheel(abs(dx)>=abs(dy) ? dx:dy,time:time,precise:precise,page:page,pages:pages)
        }
        if phase.contains(.mayBegin) {return .none}
        if phase.contains(.ended) {
            if tracking && dx != 0 {move(dx,time:time)}
            return release(at:time)
        }
        if phase.contains(.began) || time-lastEvent>=idleTimeout {
            // A new contact can arrive before a missing-end watchdog fires.
            let interrupted=tracking
            clearTouch()
            if interrupted && abs(dx)<2 {
                lastEvent=time
                return .finish(step:0,velocity:0)
            }
        }
        let previous=lastEvent
        lastEvent=time
        if tracking {
            move(dx,time:time)
            return .move(visible(position))
        }
        guard axis != .consumed else {return .none}
        pendingX+=dx;pendingY+=dy
        // Lock the axis only after the initial contact noise has passed.
        if axis == .undecided {
            if abs(pendingY)>1.25*abs(pendingX), abs(pendingY)>=6 {
                axis = .vertical
            } else if abs(pendingX)>=2, abs(pendingX)*1.25>=abs(pendingY) {
                axis = .horizontal
                self.page=page;self.pages=pages;self.width=width
                origin=unproject(startingOffset)
                position=origin
                if previous.isFinite {samples.append((previous,startingOffset))}
                move(pendingX,time:time)
                return .move(visible(position))
            }
        }
        if axis == .vertical, abs(pendingY)>=32 {
            axis = .consumed
            return step(for:pendingY,page:page,pages:pages)
        }
        return .none
    }

    /// A stopped finger is still touching. Only a missing end event needs this fallback.
    func expire(time:Double)->SwipeAction {
        guard tracking,time>=lastEvent+idleTimeout else {return .none}
        return release(at:time)
    }

    private func step(for delta:CGFloat,page:Int,pages:Int)->SwipeAction {
        let direction=delta<0 ? 1:-1
        return (0..<pages).contains(page+direction) ? .discrete(direction):.none
    }

    private func wheel(_ delta:CGFloat,time:Double,precise:Bool,page:Int,pages:Int)->SwipeAction {
        guard delta != 0 else {return .none}
        if !precise {
            guard time-lastWheel>=0.16 else {return .none}
            lastWheel=time
        } else {
            // Smooth wheel drivers emit a train of phase-less events for one notch.
            if time-lastWheel>=0.17 {wheelSum=0;wheelConsumed=false}
            lastWheel=time
            guard !wheelConsumed else {return .none}
            wheelSum+=delta
            guard abs(wheelSum)>=16 else {return .none}
            wheelConsumed=true
            return step(for:wheelSum,page:page,pages:pages)
        }
        return step(for:delta,page:page,pages:pages)
    }

    private func blocked(_ x:CGFloat)->Bool {
        (page==0 && x>0) || (page==pages-1 && x<0)
    }

    // Unit slope at zero, progressively firmer at the edge. Preserve any
    // residual beyond the normal drag range when catching an animation.
    private func visible(_ x:CGFloat)->CGFloat {
        guard blocked(x) else {return x}
        let pull=max(-width,min(width,x))
        return pull/(1+10*abs(pull)/width)+(x-pull)
    }

    private func unproject(_ x:CGFloat)->CGFloat {
        guard blocked(x) else {return x}
        let edge=max(-width/11,min(width/11,x))
        return edge/(1-10*abs(edge)/width)+(x-edge)
    }

    private func move(_ delta:CGFloat,time:Double) {
        guard delta != 0 else {return}
        // A resumed gesture may start more than one page from the new
        // logical origin. Keep that position, without exposing an extra
        // page on an ordinary swipe.
        let limit=abs(origin)>width ? abs(origin)+0.17*width:width
        let next=max(origin<0 ? -limit : -width,min(origin>0 ? limit : width,position+delta))
        if let last=samples.last, time<last.time || time-last.time>velocityWindow {
            samples.removeAll(keepingCapacity:true)
        }
        if samples.isEmpty {samples.append((time-1.0/60,visible(position)))}
        position=next
        if samples.last?.time==time && samples.count>1 {samples.removeLast()}
        samples.append((time,visible(position)))
        while samples.count>2 && samples[0].time < time-velocityWindow {samples.removeFirst()}
    }

    private func velocity(at time:Double)->CGFloat {
        guard let end=samples.last else {return 0}
        // A deliberate reversal starts a new velocity estimate. Ignore a
        // few points of jitter at lift instead of amplifying that last tick.
        var start=end
        for older in samples.dropLast().reversed() {
            let recent=end.x-start.x
            if abs(recent)>=8 && recent*(start.x-older.x)<0 {break}
            start=older
        }
        let speed=(end.x-start.x)/CGFloat(max(0.012,end.time-start.time))
        // Smoothly coast down to rest when the fingers pause before lifting.
        let u=CGFloat(max(0,min(1,(time-end.time-0.018)/0.082)))
        let fade=1-u*u*(3-2*u)
        return max(-4*width,min(4*width,speed))*fade
    }

    private func release(at time:Double)->SwipeAction {
        defer {clearTouch()}
        guard tracking else {return .none}
        let speed=velocity(at:time)
        // A second swipe can interrupt the preceding animation. Judge this
        // gesture by its own displacement, not the previous page's residual.
        let travel=position-origin
        let distance=abs(travel)
        let reversed=speed*travel<0 && abs(speed)>300 && distance<width*0.5
        let flick=distance>=18 && speed*travel>0 && abs(speed)>=580
        let far=distance>=min(width*0.17,260)
        let direction=travel<0 ? 1:-1
        let allowed=(0..<pages).contains(page+direction)
        let commit=allowed && !reversed && (far || flick)
        return .finish(step:commit ? direction:0,velocity:speed)
    }
}
