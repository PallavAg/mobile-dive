// One living shape that turns into the logo of each AI.
import SwiftUI

/// The motion, apart from any drawing. It never repeats itself exactly.
final class LogoMotion {
    /// How much of each logo there is right now. Together they are one.
    private(set) var share = [1.0, 0, 0]
    private var speed = [0.0, 0, 0]
    private(set) var time = 0.0, kick = 0.0, cloudTurn = 0.0, burstTurn = 0.0
    private var shown = 0, last: Double?

    static func place(_ brain: Brain) -> Int { brain == .skydive ? 0 : brain == .mix ? 1 : 2 }

    /// Moves on to `clock`, on springs, towards the logo of `brain`.
    func advance(to clock: Double, brain: Brain, still: Bool) {
        let goal = Self.place(brain)
        guard !still else {
            share = (0..<3).map { $0 == goal ? 1 : 0 }
            speed = [0, 0, 0]
            kick = 0; shown = goal; last = nil
            return
        }
        let step = last.map { min(0.04, max(0, clock - $0)) } ?? 0
        last = clock
        if shown != goal { shown = goal; kick = 7 }
        for index in 0..<3 {
            speed[index] += (((index == goal ? 1 : 0) - share[index]) * 70 - speed[index] * 9.5) * step
            share[index] += speed[index] * step
        }
        time += step
        kick *= exp(-3.2 * step)
        cloudTurn += (0.35 + kick) * step
        burstTurn += (0.45 + kick) * step
    }
    /// How far the tile leans.
    func rock(_ still: Bool) -> Double { still ? 0 : sin(time * 1.3) * 0.1 + kick * 0.35 }

    /// Distances from the centre all the way round, for a logo about 188 wide.
    func outline(still: Bool) -> [Double] {
        let count = Self.cloud.count, step = 2 * Double.pi / Double(count), rock = rock(still)
        return (0..<count).map { index in
            let angle = Double(index) * step
            var cloud = Self.at(Self.cloud, angle - cloudTurn), ray = Self.at(Self.burst, angle - burstTurn), tile = Self.tile(angle - rock)
            if !still {
                cloud *= 1 + 0.035 * sin(3 * angle + time * 2.1) + 0.03 * sin(2 * angle - time * 1.6)
                // Only the rays stretch, not what they grow from.
                if ray > 34 { ray = 34 + (ray - 34) * (0.95 + 0.13 * sin(2 * angle - time * 3.4) + 0.08 * sin(5 * angle + time * 4.3)) }
                tile *= 1 + 0.014 * sin(2 * angle + time * 2.2)
            }
            return max(8, share[0] * cloud + share[1] * ray + share[2] * tile)
        }
    }
    /// The second layer of the cloud. It turns the other way.
    func inner() -> [Double] {
        let count = 120, step = 2 * Double.pi / Double(count)
        return (0..<count).map { Self.at(Self.cloud, Double($0) * step + cloudTurn * 1.4) * 0.7 }
    }

    private static func tile(_ angle: Double) -> Double { 74 / pow(pow(abs(cos(angle)), 5.2) + pow(abs(sin(angle)), 5.2), 1 / 5.2) }
    private static func at(_ list: [Int16], _ angle: Double) -> Double {
        let count = Double(list.count)
        var spot = (angle / (2 * .pi) * count).truncatingRemainder(dividingBy: count)
        if spot < 0 { spot += count }
        let index = Int(spot) % list.count, part = spot - spot.rounded(.down)
        return (Double(list[index]) * (1 - part) + Double(list[(index + 1) % list.count]) * part) / 10
    }
    // Both logos, traced from their middle. In tenths.
    private static let cloud: [Int16] = [
        931, 932, 933, 933, 934, 935, 935, 936, 936, 936, 937, 937, 937, 937, 937, 936, 936, 935, 935, 934, 933, 932, 931, 930, 929, 928, 926, 925, 923, 921,
        919, 916, 914, 911, 908, 905, 902, 898, 894, 890, 885, 880, 875, 870, 865, 860, 855, 851, 847, 845, 843, 843, 844, 846, 849, 853, 858, 863, 868, 874,
        879, 883, 888, 892, 896, 900, 903, 907, 910, 912, 915, 918, 920, 922, 924, 926, 927, 929, 930, 931, 932, 933, 934, 935, 935, 936, 936, 937, 937, 937,
        937, 937, 937, 937, 937, 936, 936, 936, 935, 934, 933, 932, 931, 930, 929, 927, 925, 924, 922, 920, 918, 916, 914, 911, 909, 906, 902, 899, 894, 890,
        885, 881, 875, 870, 865, 860, 855, 851, 848, 845, 844, 843, 844, 847, 850, 854, 858, 863, 868, 874, 878, 883, 887, 892, 896, 899, 903, 906, 910, 913,
        916, 918, 920, 922, 924, 926, 927, 929, 930, 931, 932, 933, 934, 934, 935, 936, 936, 937, 937, 937, 937, 937, 937, 937, 937, 936, 936, 936, 935, 934,
        933, 932, 931, 930, 929, 927, 926, 924, 923, 921, 919, 916, 914, 911, 908, 905, 902, 898, 894, 890, 886, 881, 876, 871, 866, 861, 856, 852, 848, 845,
        844, 843, 844, 846, 849, 853, 858, 863, 868, 873, 878, 883, 888, 892, 897, 900, 904, 907, 910, 913, 916, 918, 920, 922, 924, 926, 927, 928, 930, 931,
        932, 932, 933, 934, 934, 935, 935, 936, 936, 936, 937, 937, 937, 937, 937, 936, 936, 935, 935, 934, 933, 932, 931, 930, 929, 928, 926, 925, 923, 921,
        919, 916, 914, 911, 908, 905, 902, 898, 894, 890, 885, 880, 875, 870, 865, 860, 855, 851, 847, 845, 843, 843, 844, 846, 849, 853, 858, 863, 868, 874,
        879, 883, 888, 892, 896, 900, 903, 907, 910, 912, 915, 918, 920, 922, 924, 926, 927, 929, 930, 931, 932, 933, 934, 935, 935, 936, 936, 937, 937, 937,
        937, 937, 937, 937, 937, 937, 936, 936, 935, 934, 933, 932, 931, 930, 929, 927, 925, 924, 922, 920, 918, 916, 914, 911, 909, 906, 902, 899, 895, 890,
        886, 881, 876, 871, 865, 860, 855, 851, 848, 845, 844, 843, 844, 847, 850, 854, 858, 863, 868, 874, 878, 883, 887, 892, 896, 899, 903, 906, 910, 913,
        916, 918, 920, 922, 924, 926, 927, 929, 930, 931, 932, 933, 934, 934, 935, 936, 936, 937, 937, 937, 937, 937, 937, 937, 937, 936, 936, 936, 935, 934,
        933, 932, 931, 930, 929, 927, 926, 924, 923, 921, 919, 916, 914, 911, 908, 905, 902, 898, 894, 890, 886, 881, 876, 871, 866, 861, 856, 852, 848, 845,
        844, 843, 844, 846, 849, 853, 858, 863, 868, 873, 878, 883, 888, 892, 897, 900, 904, 907, 910, 913, 916, 918, 920, 922, 924, 926, 927, 928, 930, 931]
    private static let burst: [Int16] = [
        862, 873, 884, 894, 903, 910, 916, 920, 922, 922, 922, 920, 916, 911, 905, 897, 887, 878, 866, 852, 820, 746, 669, 604, 549, 504, 468, 442, 433, 430,
        428, 426, 425, 423, 427, 448, 480, 519, 566, 620, 682, 735, 756, 768, 778, 787, 794, 802, 809, 814, 818, 821, 822, 822, 821, 819, 816, 812, 807, 801,
        794, 786, 777, 768, 758, 735, 683, 621, 565, 524, 512, 542, 592, 656, 731, 799, 828, 841, 851, 861, 870, 878, 884, 889, 894, 896, 897, 897, 896, 892,
        887, 881, 873, 865, 855, 844, 832, 807, 744, 668, 606, 554, 509, 474, 456, 453, 455, 456, 457, 458, 458, 459, 459, 461, 473, 504, 550, 601, 654, 702,
        723, 733, 743, 752, 760, 768, 774, 779, 783, 787, 789, 790, 790, 788, 787, 783, 779, 774, 767, 759, 751, 742, 734, 723, 704, 656, 598, 548, 509, 494,
        521, 570, 627, 696, 776, 846, 873, 886, 898, 908, 917, 924, 931, 936, 938, 939, 939, 937, 933, 928, 922, 914, 904, 893, 883, 869, 836, 758, 677, 612,
        557, 513, 473, 441, 410, 385, 364, 353, 349, 347, 350, 363, 382, 407, 436, 466, 505, 550, 602, 665, 730, 765, 779, 790, 800, 808, 815, 822, 829, 833,
        837, 839, 840, 839, 837, 835, 832, 826, 820, 812, 803, 793, 783, 772, 749, 696, 628, 569, 520, 480, 449, 435, 453, 490, 536, 589, 653, 724, 788, 816,
        827, 837, 847, 856, 863, 869, 874, 878, 880, 881, 881, 879, 876, 872, 866, 859, 851, 841, 830, 818, 798, 752, 682, 615, 562, 516, 476, 456, 472, 507,
        553, 606, 667, 718, 739, 750, 760, 768, 776, 784, 791, 797, 801, 804, 806, 808, 807, 805, 802, 799, 795, 789, 782, 774, 766, 757, 747, 735, 708, 647,
        584, 534, 494, 461, 441, 436, 435, 435, 434, 433, 434, 434, 433, 432, 432, 438, 463, 499, 545, 595, 656, 734, 807, 847, 864, 876, 886, 896, 904, 911,
        916, 920, 923, 924, 923, 921, 917, 911, 904, 896, 887, 877, 865, 848, 809, 730, 654, 592, 538, 495, 473, 488, 524, 571, 632, 699, 758, 783, 794, 803,
        811, 820, 829, 835, 840, 844, 847, 848, 848, 847, 844, 840, 834, 829, 823, 814, 805, 796, 786, 765, 715, 650, 588, 537, 497, 461, 429, 400, 378, 362,
        361, 375, 395, 421, 449, 483, 525, 574, 632, 703, 778, 826, 845, 857, 867, 875, 883, 891, 897, 901, 904, 906, 906, 905, 902, 897, 890, 882, 874, 865,
        854, 843, 821, 765, 689, 626, 571, 523, 490, 489, 519, 565, 623, 683, 720, 736, 745, 754, 762, 770, 777, 784, 788, 791, 794, 797, 798, 798, 796, 793,
        790, 785, 779, 771, 764, 756, 747, 738, 723, 689, 630, 575, 528, 485, 456, 449, 449, 451, 452, 452, 453, 455, 461, 487, 531, 585, 648, 720, 799, 844]
}

/// Decoration. What it shows is said in words beside it.
struct LivingLogo: View {
    let brain: Brain
    /// Off while nobody can see it.
    var on = true
    @State private var motion = LogoMotion()
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        TimelineView(.animation(paused: reduced || !on)) { clock in
            Canvas { context, size in
                // Out of sight it rests where it is. With Reduce Motion it never moves.
                if on || reduced { motion.advance(to: clock.date.timeIntervalSinceReferenceDate, brain: brain, still: reduced) }
                draw(&context, size)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let time = motion.time, share = motion.share, still = reduced
        func seen(_ value: Double) -> Double { max(0, min(1, value)) }
        // The canvas has room around the logo for what sways out.
        let scale = min(size.width, size.height) / Self.room * (still ? 1 : 1 + 0.025 * sin(time * 2.3) + min(motion.kick, 4) * 0.012)
        context.translateBy(x: size.width / 2, y: size.height / 2 + (still ? 0 : sin(time * 1.7) * 5) * scale)
        context.scaleBy(x: scale, y: scale)

        let lift = 1.1 * seen(1 - (share.max() ?? 1))
        let colors = (0..<3).map { stop in
            let parts = (0..<3).map { part in
                let value = seen((0..<3).reduce(0) { $0 + share[$1] * Self.skins[$1][stop][part] } / 255)
                return value + (1 - value) * lift
            }
            return Color(red: parts[0], green: parts[1], blue: parts[2])
        }
        context.fill(Self.path(motion.outline(still: still)), with: .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: -60, y: -75), endPoint: CGPoint(x: 55, y: 80)))
        if share[0] > 0.02 { context.fill(Self.path(motion.inner()), with: .color(.white.opacity(0.16 * seen(share[0])))) }

        let pointer = max(0, share[0] * 72 + share[1] * 58)
        if pointer > 1 {
            var mark = context
            mark.translateBy(x: 3 + (still ? 0 : sin(time * 1.9) * 4), y: 1 + (still ? 0 : sin(time * 2.6) * 3))
            mark.rotate(by: .degrees((still ? 0 : sin(time * 1.5) * 9) - share[2] * 160))
            mark.fill(FlightPointer().path(in: CGRect(x: -0.47 * pointer, y: -0.47 * pointer, width: pointer, height: pointer)), with: .color(.white))
        }
        let shown = share[2] * (still ? 1 : 1 + 0.04 * sin(time * 2.9))
        if shown > 0.02 {
            var mark = context
            mark.opacity = seen(share[2] * 1.6 - 0.4)
            mark.rotate(by: .radians(motion.rock(still)))
            mark.scaleBy(x: shown, y: shown)
            mark.fill(Self.routes, with: .color(Color(red: 200 / 255, green: 1, blue: 0)), style: FillStyle(eoFill: true))
        }
    }
    static let room = 236.0
    private static func path(_ distances: [Double]) -> Path {
        Path { path in
            path.addLines(distances.enumerated().map { index, distance in
                let angle = Double(index) / Double(distances.count) * 2 * .pi
                return CGPoint(x: distance * cos(angle), y: distance * sin(angle))
            })
            path.closeSubpath()
        }
    }
    /// From the upper left to the lower right, for each logo.
    private static let skins: [[[Double]]] = [
        [[125, 235, 239], [36, 167, 249], [18, 104, 238]],
        [[226, 138, 107], [217, 119, 87], [205, 104, 72]],
        [[38, 40, 43], [23, 24, 26], [16, 17, 19]],
    ]
    /// OpenRouter's mark, 90 wide.
    private static let routes = Path { path in
        path.addArc(center: CGPoint(x: 98.5, y: 119.5), radius: 51.8, startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
        path.addArc(center: CGPoint(x: 161, y: 98.8), radius: 31.1, startAngle: .degrees(270), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: 191.6, y: 160.7))
        path.addArc(center: CGPoint(x: 187.3, y: 165.2), radius: 6.1, startAngle: .degrees(-45), endAngle: .degrees(90), clockwise: false)
        path.closeSubpath()
        path.addEllipse(in: CGRect(x: 67.4, y: 88.4, width: 62.2, height: 62.2))
    }
    .applying(CGAffineTransform(translationX: -120.2, y: -119.5).concatenating(CGAffineTransform(scaleX: 0.62, y: 0.62)))
}
