import Foundation
/// Apple's picker may still own focus after the first media callback. Require
/// a short continuous interval back in the host before starting a paid call.
struct StartGate {
    private var activeAt:Double?
    mutating func sample(active:Bool,at time:Double)->Bool {
        guard active else {activeAt=nil;return false}
        if activeAt==nil {activeAt=time}
        guard let activeAt else {return false}
        return time-activeAt >= 0.28
    }
}

/// iOS leaves its sharing panel open after the owner chose to share, and the call
/// can't start behind it. A tap outside closes it, which the owner would do next.
/// Only for a moment after the choice, and never once the app is in front again.
struct SharePanelTap {
    /// Beside the panel, its text and its microphone button on every upright iPhone.
    static let place=CGPoint(x:0.06,y:0.68)
    private static let pause=0.7
    private let began:Double
    private var tappedAt:Double?
    private var taps=0
    init(at time:Double) {began=time}
    mutating func due(active:Bool,at time:Double)->Bool {
        guard !active,taps<2,time-began<3,time-began>=0.15,tappedAt.map({time-$0>=Self.pause}) ?? true else {return false}
        taps+=1;tappedAt=time
        return true
    }
}

/// Reject missing, stale host and changing foreground results. A single
/// successful lookup after a gap never counts as a stable screen.
struct ControlFrontGate {
    private var last:Int32?
    private var gate=StartGate()
    private var sampledAt:Double?
    mutating func sample(_ pid:Int32?,at time:Double)->Int32? {
        let valid=pid.flatMap { $0>0 && $0 != ProcessInfo.processInfo.processIdentifier ? $0:nil }
        // Samples collected during signaling count only when continuous.
        // A suspended task must establish a fresh interval before arming.
        if valid != last || sampledAt.map({time < $0 || time-$0 > 0.25}) == true {
            gate=StartGate();last=valid
        }
        sampledAt=time
        return gate.sample(active:valid != nil,at:time) ? valid:nil
    }
}
