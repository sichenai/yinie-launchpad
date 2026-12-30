import AppKit

// Return one simulated five-finger open / close pair for the window integration test.
func checkPinchCounts(_ require:(Bool,String)->Void) -> [GestureFrame] {
    func hand(_ radius:Double, _ dx:Double=0)->[Int32:CGPoint] {
        var points=[Int32:CGPoint]()
        for i in 0..<5 {
            let angle=Double(i)*2*Double.pi/5
            points[Int32(i)]=CGPoint(x:0.5+dx+radius*cos(angle)/1.52,y:0.5+radius*sin(angle))
        }
        return points
    }
    var pinch=Pinch()
    var time=0.0
    var frames=[GestureFrame](),triggers=[Int]()
    func feed(_ points:[Int32:CGPoint],after dt:Double=0.04) {
        time += dt
        let direction=pinch.update(points,time:time)
        if direction != 0 {triggers.append(direction)}
        if let frame=pinch.event {frames.append(frame)}
    }
    feed(hand(0.24));feed(hand(0.24,0.15));feed(hand(0.24,-0.15))
    require(frames.isEmpty && triggers.isEmpty,"five-finger swipes do not trigger a pinch")
    feed(hand(0.21));feed(hand(0.18));feed(hand(0.18),after:1.2)
    require(frames.count==3 && frames[0].phase == .began && frames[0].visibility<frames[1].visibility
            && frames[1].visibility==frames[2].visibility,"five-finger pinch follows and holds")
    feed(hand(0.13));feed([:])
    require(frames.last?.phase == .ended && frames.last?.commit==true && triggers==[1],
            "five-finger pinch opens exactly once")
    feed(hand(0.13));feed(hand(0.17));feed(hand(0.21));feed(hand(0.25));feed([:])
    require(frames[5].phase == .began && frames[5].visibility>frames[6].visibility
            && frames.last?.phase == .ended && frames.last?.commit==true && triggers==[1,-1],
            "five-finger spread closes exactly once")
    let openAndClose=frames
    for opening in [true,false] {
        frames=[];triggers=[]
        let start=opening ? 0.24:0.13
        let full=opening ? 0.13:0.24
        feed(hand(start));feed(hand(full));feed(hand(start));feed([:])
        require(frames.count==3 && frames[0].commit && frames[1].travel==0 && !frames[2].commit
                && triggers.count==1,"five-finger \(opening ? "pinch":"spread") can reverse and cancel")
    }

    // The extra finger is deliberately far from the other four. Its presence
    // alone would move the mean radius enough to cross the commitment threshold.
    func four(_ radius:Double)->[Int32:CGPoint] {
        [0:CGPoint(x:0.50,y:0.5-radius),1:CGPoint(x:0.50,y:0.5+radius),
         2:CGPoint(x:0.50-radius/1.52,y:0.5),3:CGPoint(x:0.50+radius/1.52,y:0.5)]
    }
    let arbitraryThumb=CGPoint(x:0.04,y:0.93)
    func five(_ radius:Double)->[Int32:CGPoint] {
        var h=four(radius);h[4]=arbitraryThumb;return h
    }
    frames=[];triggers=[]
    feed(four(0.21));feed(five(0.21));feed(four(0.21));feed(five(0.21));feed([:])
    require(frames.isEmpty && triggers.isEmpty,"landing and lifting a fifth finger alone causes no action")
    feed(four(0.21));feed(four(0.18));feed(five(0.18));feed(four(0.18))
    require(frames.count==3 && frames.allSatisfy{$0.travel==frames[0].travel && !$0.commit}
            && frames.last?.phase == .moved,"four to five to four preserves partial progress")
    feed(five(0.15));feed(four(0.13))
    require(frames.last?.commit==true && triggers==[1] && frames[3].travel>frames[2].travel
            && frames[4].travel>frames[3].travel,"motion across changing finger counts is preserved")
    feed(five(0.13));feed(four(0.13));feed(four(0.13).filter{$0.key != 3})
    feed(five(0.25));feed(five(0.08));feed([:])
    require(frames.filter{$0.phase == .began}.count==1 && frames.filter{$0.phase == .ended}.count==1
            && frames.last?.commit==true && triggers==[1],"staggered lift never retriggers")
    frames=[];triggers=[]
    feed(five(0.12));feed(four(0.20));feed(five(0.20));feed(four(0.12));feed([:])
    require(frames.count==4 && frames[0].commit && !frames[0].opening && frames[1].travel==frames[0].travel
            && frames.last?.commit==false && triggers==[-1],"spread can start and reverse during finger changes")
    frames=[];triggers=[]
    feed(hand(0.24));feed(hand(0.15))
    feed(Dictionary(uniqueKeysWithValues:four(0.12).map{($0.key+10,$0.value)}))
    require(frames.last?.phase == .ended && frames.last?.commit==false,"unrelated contacts cancel instead of confirming")

    func replay(_ samples:[(Int,Double)],liftMS:Int,fiveFingers:Bool=false) -> Bool? {
        pinch=Pinch();frames=[];triggers=[]
        for (ms,radius) in samples {
            time=Double(ms)/1000
            feed(fiveFingers ? hand(radius) : four(radius),after:0)
        }
        time=Double(liftMS)/1000
        feed([:],after:0)
        return frames.last?.phase == .ended ? frames.last?.commit : nil
    }
    // Hold the trajectory fixed while varying lift time, including a silent hold.
    func rebound(peak:Double=0.18,to radius:Double=0.20,liftMS:Int=110) -> Bool? {
        replay([(0,0.24),(25,0.21),(60,peak),(90,radius)],liftMS:liftMS)
    }
    require(rebound()==true && triggers==[1] && frames.count==4 && frames[1].commit
            && !frames[2].commit && frames[2].travel<frames[1].travel,
            "quick rebound follows the fingers and opens only on release without firing twice")
    require(rebound(peak:0.197)==false && triggers.isEmpty,"same endpoint without crossing never opens")
    require(rebound(liftMS:210)==true && rebound(liftMS:211)==false,
            "lift gets 150 ms from reaching the opening distance, including the boundary")
    // At radius 0.24 the threshold is 0.045. Half of it leaves a radius of 0.2175.
    require(rebound(to:0.217)==true && rebound(to:0.218)==false && rebound(to:0.23)==false,
            "quick rebound needs half the opening distance and allows deliberate cancellation")
    let quick=[(0,0.24),(25,0.21),(80,0.20),(115,0.19),(160,0.198)]
    for fiveFingers in [false,true] {
        require(replay(quick,liftMS:190,fiveFingers:fiveFingers)==true && triggers==[1],
                "\(fiveFingers ? "five":"four")-finger light rebound opens 75 ms after crossing, 165 ms after preview")
    }
    require(replay([(0,0.24),(25,0.21),(175,0.19),(200,0.20)],liftMS:220)==true
            && replay([(0,0.24),(25,0.21),(176,0.19),(200,0.20)],liftMS:220)==false,
            "a slow pinch does not gain the quick rebound allowance")
    require(replay([(0,0.24),(25,0.21),(60,0.18),(190,0.17),(220,0.20)],liftMS:245)==false,
            "holding or pinching deeper never restarts the release clock")
    require(replay([(0,0.24),(60,0.18),(90,0.23),(120,0.20)],liftMS:135)==false,
            "a clear reversal disarms the allowance even if fingers drift inward again")
    require(replay([(0,0.24),(20,0.18),(30,0.20)],liftMS:60)==true && triggers.isEmpty,
            "a very early peak followed by a sustained pinch works only on release")
    require(replay([(0,0.24),(20,0.18)],liftMS:60)==false && triggers.isEmpty
            && replay([(0,0.24),(20,0.18),(22,0.20)],liftMS:23)==false && triggers.isEmpty,
            "a lone transient before 24 ms or a shorter touch cannot open")
    frames=[];triggers=[]
    feed(four(0.24));feed(four(0.20));feed([:])
    require(frames.last?.commit==false && triggers.isEmpty,
            "a new pinch cannot inherit the previous opening distance")
    frames=[];triggers=[]
    feed(hand(0.24));feed(hand(0.18));feed(hand(0.20));feed([:])
    require(frames.last?.phase == .ended && frames.last?.commit==true && triggers==[1],
            "five-finger quick rebound also opens once")
    frames=[];triggers=[]
    feed(four(0.13));feed(four(0.20));feed(four(0.17));feed([:])
    require(frames.last?.phase == .ended && frames.last?.commit==false && triggers==[-1],
            "quick rebound while closing still cancels the spread")
    return openAndClose
}
