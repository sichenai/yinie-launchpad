import Foundation

/// Translation in points, velocity in points per second. The target of the
/// damped spring moves into place over the first few milliseconds, so that
/// lifting a stationary finger doesn't introduce a step in acceleration.
struct PageSpring {
    struct Sample {
        let x: CGFloat
        let velocity: CGFloat
    }
    let start: CGFloat
    let target: CGFloat
    let initialVelocity: CGFloat
    let duration: Double
    private let decay, angular, drive, cosine, sine, lead: Double
    private let excess, brake: Double

    init(from x: CGFloat, to target: CGFloat, velocity: CGFloat, width: CGFloat) {
        self.start=x
        self.target=target
        self.initialVelocity=velocity
        let distance=Double(x-target)
        let span=max(1,Double(width))
        let fraction=min(1,abs(distance)/span)
        let length=sqrt(fraction)
        let flick=min(1,abs(Double(velocity))/(span*2.8))
        // Short returns feel lighter. A fast flick shortens the response but
        // never imposes a minimum speed at release.
        // Cover at least 95% of a full page from rest in the 260 ms launch
        // interval. Keep the slow tail so the last pixels never snap.
        let omega=26.0-6.5*length+1.45*flick
        decay=0.94*omega
        angular=sqrt(omega*omega-decay*decay)
        drive=1/(0.016+0.010*length)
        duration=(7.7+1.15*length)/omega

        // A short remaining distance and very high momentum would send the
        // last page far past its edge. Brake just the excess over a short
        // interval. The two velocity components still sum to the measured one.
        let limit=0.64*omega*abs(distance)
        let v=max(-limit,min(limit,Double(velocity)))
        excess=Double(velocity)-v
        brake=max(2.5*omega,abs(excess)/(0.017*span))
        let diff=drive-decay
        lead=(omega*omega*distance+2*decay*v)/(diff*diff+angular*angular)
        cosine=distance-lead
        sine=(v+drive*lead+decay*cosine)/angular
    }

    func sample(at t:Double) -> Sample {
        if t<=0 {return Sample(x:start,velocity:initialVelocity)}
        if t>=duration {return Sample(x:target,velocity:0)}
        let a=cos(angular*t), b=sin(angular*t)
        let envelope=exp(-decay*t)
        let wave=envelope*(cosine*a+sine*b)
        let transient=lead*exp(-drive*t)
        let tail=excess*exp(-brake*t)
        let remaining=wave+transient+tail*t
        let rate=angular*envelope*(sine*a-cosine*b) - decay*wave - drive*transient + tail*(1-brake*t)
        // Taper the subpixel tail continuously to an exact rest, even at 2x.
        let end=0.065
        let u=min(1,(duration-t)/end)
        let weight=u*u*(3-2*u)
        let derivative = -6*u*(1-u)/end
        return Sample(x:target+CGFloat(remaining*weight),velocity:CGFloat(rate*weight+remaining*derivative))
    }

    // The render server interpolates this time-based path, at the display's
    // own cadence. No per-frame layout, timers or main-thread drawing.
    func positions() -> [NSNumber] {
        let steps=Int(ceil(duration*240))
        return (0...steps).map { i in
            NSNumber(value:Double(sample(at:duration*Double(i)/Double(steps)).x))
        }
    }
}
