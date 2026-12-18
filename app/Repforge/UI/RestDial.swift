import SwiftUI

/// Time ranges used by the rest dial and the advice card.
enum RestZone {
    case quick, efficient, growth, strength, heaviest

    init(seconds: Int) {
        switch seconds {
        case ..<60: self = .quick
        case 60..<120: self = .efficient
        case 120..<180: self = .growth
        case 180...300: self = .strength
        default: self = .heaviest
        }
    }

    var color: Color {
        switch self {
        case .quick: Theme.cyan
        case .efficient: Theme.green
        case .growth: Theme.blue
        case .strength, .heaviest: Theme.orange
        }
    }

    var label: String {
        switch self {
        case .quick: "Quick"
        case .efficient: "Time efficient"
        case .growth: "Build muscle"
        case .strength, .heaviest: "Increase strength"
        }
    }

    var title: String {
        switch self {
        case .quick: "Keeps the session moving"
        case .efficient: "More sets per session"
        case .growth: "A small edge for growth"
        case .strength: "Heavy sets stay heavy"
        case .heaviest: "For your heaviest sets"
        }
    }

    var rangeText: String {
        switch self {
        case .quick: "< 1:00"
        case .efficient: "1:00\u{2013}1:59"
        case .growth: "2:00\u{2013}2:59"
        case .strength: "3:00\u{2013}10:00"
        case .heaviest: "Limited research"
        }
    }

    var body: String {
        switch self {
        case .quick: "Short rests keep your heart rate up and sessions quick. About half of your muscles\u{2019} quick energy returns within the first minute, so expect fewer total reps across sets."
        case .efficient: "60 to 120 seconds is enough to maximize strength gains for newer lifters. Muscle growth differs little between rest lengths."
        case .growth: "Resting over a minute may give a small edge for muscle growth and keeps your reps up across sets. In one study of trained lifters, 3-minute rests beat 1-minute rests."
        case .strength: "Trained lifters need more than 2 minutes between sets to maximize strength. Quick energy keeps refilling for several minutes."
        case .heaviest: "Rests past 5 minutes are mostly used before near-max singles and doubles. Quick energy keeps refilling for several minutes, but research beyond 5 minutes is limited."
        }
    }

    var goodFor: String {
        switch self {
        case .quick: "Circuits, conditioning and short sessions"
        case .efficient: "Isolation and machine work"
        case .growth: "Hard compound sets for size"
        case .strength, .heaviest: "Heavy free-weight lifts like squats and deadlifts"
        }
    }
}

/// Pure mapping between seconds and dial angle (degrees clockwise from 12 o'clock).
enum RestScale {
    static let minSeconds = 5
    static let maxSeconds = 600

    static func angle(for seconds: Int) -> Double {
        let s = Double(min(max(seconds, 0), maxSeconds))
        if s <= 300 { return s * 0.9 }
        return 270 + (s - 300) / 300 * 90
    }

    static func seconds(for angle: Double) -> Int {
        let a = min(max(angle, 0), 360)
        let value: Int
        if a <= 270 {
            value = Int((a / 0.9).rounded())
        } else {
            let raw = 300 + (a - 270) / 90 * 300
            value = Int((raw / 15).rounded()) * 15
        }
        return min(max(value, minSeconds), maxSeconds)
    }

    static func stepUp(_ s: Int) -> Int { s < 300 ? 1 : 15 }
    static func stepDown(_ s: Int) -> Int { s <= 300 ? 1 : 15 }

    static func clock(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct RestDial: View {
    @Binding var seconds: Int

    private let labeled: [Int] = [60, 120, 180, 240, 300, 450, 600]

    var body: some View {
        VStack(spacing: 12) {
            dial
            controls
        }
        .frame(maxWidth: .infinity)
    }

    private func set(_ new: Int) {
        let clamped = min(max(new, RestScale.minSeconds), RestScale.maxSeconds)
        guard clamped != seconds else { return }
        let old = seconds
        let crossed = clamped > 300 ? clamped != old : clamped / 5 != old / 5
        seconds = clamped
        if crossed { Haptics.selection() }
    }

    private static func point(_ c: CGPoint, _ deg: Double, _ r: CGFloat) -> CGPoint {
        let rad = deg * Double.pi / 180
        return CGPoint(x: c.x + r * CGFloat(sin(rad)), y: c.y - r * CGFloat(cos(rad)))
    }

    private var dial: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, 320)
            let outer = side / 2 - 4
            let bandOuter = outer - 12
            let bandWidth: CGFloat = 30
            let bandMid = bandOuter - bandWidth / 2
            let discR = bandOuter - bandWidth - 4
            let labelR = discR - 16
            let center = CGPoint(x: side / 2, y: side / 2)
            let current = RestScale.angle(for: seconds)
            let zone = RestZone(seconds: seconds)
            let labeledAngles = Set(labeled.map { Int(RestScale.angle(for: $0).rounded()) % 360 })

            ZStack {
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width / 2, y: size.height / 2)
                    // Track band.
                    var track = Path()
                    track.addEllipse(in: CGRect(x: c.x - bandMid, y: c.y - bandMid, width: bandMid * 2, height: bandMid * 2))
                    ctx.stroke(track, with: .color(Color.white.opacity(0.06)), lineWidth: bandWidth)
                    // Ticks.
                    for i in 0..<120 {
                        let deg = Double(i) * 3
                        let isLabel = labeledAngles.contains(i * 3)
                        var tick = Path()
                        tick.move(to: RestDial.point(c, deg, outer))
                        tick.addLine(to: RestDial.point(c, deg, outer - (isLabel ? 9 : 5)))
                        ctx.stroke(tick, with: .color(Color.white.opacity(isLabel ? 0.45 : 0.2)), lineWidth: 1)
                    }
                    // Progress bars.
                    var deg = 0.0
                    while deg < current {
                        let z = RestZone(seconds: RestScale.seconds(for: deg + 1.5))
                        var bar = Path()
                        bar.move(to: RestDial.point(c, deg + 1.5, bandOuter))
                        bar.addLine(to: RestDial.point(c, deg + 1.5, bandOuter - bandWidth))
                        ctx.stroke(bar, with: .color(z.color), lineWidth: 2.2)
                        deg += 3
                    }
                }
                .frame(width: side, height: side)

                Circle().fill(Color.black.opacity(0.35))
                    .frame(width: discR * 2, height: discR * 2)

                ForEach(labeled, id: \.self) { s in
                    let p = RestDial.point(center, RestScale.angle(for: s), labelR)
                    Text(RestScale.clock(s))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .position(x: p.x, y: p.y)
                }

                VStack(spacing: 4) {
                    Text(RestScale.clock(seconds))
                        .font(.system(size: 64, weight: .ultraLight))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    HStack(spacing: 6) {
                        Circle().fill(zone.color).frame(width: 8, height: 8)
                        Text(zone.label).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(width: discR * 1.5)

                let kp = RestDial.point(center, current, bandMid)
                ZStack {
                    Circle().fill(Color.white).frame(width: 30, height: 30)
                    Circle().fill(zone.color).frame(width: 22, height: 22)
                    Circle().fill(Color.white).frame(width: 6, height: 6)
                }
                .shadow(color: zone.color.opacity(0.8), radius: 8)
                .position(x: kp.x, y: kp.y)
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in
                        let dx = Double(value.location.x - center.x)
                        let dy = Double(value.location.y - center.y)
                        var deg = atan2(dx, -dy) * 180 / Double.pi
                        if deg < 0 { deg += 360 }
                        // Ignore jumps across the 0 point.
                        if abs(deg - RestScale.angle(for: seconds)) > 180 { return }
                        set(RestScale.seconds(for: deg))
                    }
            )
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Rest between sets")
            .accessibilityValue(RestScale.clock(seconds))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: set(seconds + RestScale.stepUp(seconds))
                case .decrement: set(seconds - RestScale.stepDown(seconds))
                @unknown default: break
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 320)
    }

    private var controls: some View {
        let up = RestScale.stepUp(seconds)
        let down = RestScale.stepDown(seconds)
        return HStack {
            Button { set(seconds - down) } label: {
                Text(down == 15 ? "\u{2212}15s" : "\u{2212}1s")
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .accessibilityLabel(down == 15 ? "15 seconds shorter" : "1 seconds shorter")
            Spacer()
            Text(seconds > 300 ? "Past 5:00 \u{00B7} 15 s steps" : "Drag the ring")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button { set(seconds + up) } label: {
                Text(up == 15 ? "+15s" : "+1s")
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .tint(.primary)
            .accessibilityLabel(up == 15 ? "15 seconds longer" : "1 seconds longer")
        }
    }
}

struct RestAdviceCard: View {
    let seconds: Int

    var body: some View {
        let zone = RestZone(seconds: seconds)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(zone.title.uppercased())
                    .font(.system(size: 13, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(zone.color)
                Spacer()
                Text(zone.rangeText)
                    .font(.system(size: 13, design: .monospaced))
                    .tracking(1.5)
                    .foregroundStyle(.secondary)
            }
            Text(zone.body).font(.body).foregroundStyle(.primary)
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("GOOD FOR")
                    .font(.system(size: 12, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
                Text(zone.goodFor).font(.subheadline)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22).fill(zone.color.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(zone.color.opacity(0.45), lineWidth: 1))
    }
}
