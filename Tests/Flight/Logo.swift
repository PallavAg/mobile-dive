// Checks for the living logo.
import Foundation

@main enum LogoChecks {
    static func main() {
        func check(_ ok: Bool, _ what: String) { if !ok { print("FAILED: " + what); exit(1) } }
        let motion = LogoMotion()
        var clock = 1000.0, before = [Double]()
        for (brain, place) in [(Brain.skydive, 0), (.mix, 1), (.router, 2), (.mix, 1), (.skydive, 0)] {
            for frame in 0..<180 {
                clock += 1 / 60
                motion.advance(to: clock, brain: brain, still: false)
                let now = motion.outline(still: false)
                check(abs(motion.share.reduce(0, +) - 1) < 0.001, "the three always make one shape")
                check(now.allSatisfy { $0.isFinite && $0 >= 8 && $0 < 118 }, "it stays inside its room: \(now.max()!)")
                check(before.isEmpty || zip(before, now).contains { abs($0 - $1) > 0.01 }, "it never stands still")
                before = now
                if frame == 179 { check(motion.share[place] > 0.98, "\(brain) is reached within three seconds") }
            }
        }
        // Coming back after a while doesn't jump.
        let turn = motion.cloudTurn
        motion.advance(to: clock + 600, brain: .skydive, still: false)
        check(motion.cloudTurn - turn < 0.1, "no jump after a pause")
        // Reduce Motion.
        motion.advance(to: clock + 601, brain: .router, still: true)
        let first = motion.outline(still: true)
        motion.advance(to: clock + 605, brain: .router, still: true)
        check(motion.share == [0, 0, 1] && first == motion.outline(still: true), "it stands still when asked to")
        print("Passed the living logo")
    }
}
