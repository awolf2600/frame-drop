import SwiftUI

/// The app icon, drawn live so it can move. It sits still until a file is held over the window, when the
/// arrow bobs, and while files are sending the arrow keeps dropping into the headset, which squints happily.
/// It's red with an X in place of the arrow while the Frame isn't connected. As it connects, blue fills it from
/// the bottom, the X floats away, and the arrow comes up from behind the headset. While a file is held over the
/// window and nothing can be sent, the headset shakes its head no, pauses, and shakes it again.
/// Drawn in the app icon's 1024-point space, with y pointing down. make-icon.swift uses this drawing too.
struct DropIcon: View {
    enum Connection: Equatable { case offline, waitingForNetwork, connecting, ready }

    var isHovering: Bool
    var isSending: Bool
    var connection: Connection
    /// Something is held over the window, but nothing can be sent.
    var isRefusing: Bool
    @State private var motion = Motion.still
    /// When something was first held over it. The shakes and pauses count from here.
    @State private var turnStart: Date?
    /// How much of each shake shows: all of it while something is held over it, then dying away.
    @State private var turnAmount = Ease(0)
    /// How much of the icon is blue, from 0 to 1.
    @State private var fill: Ease
    /// Where the arrow is: 0 hidden behind the headset, 1 in its place.
    @State private var rise: Ease
    /// Until when the fill and the arrow are moving. Far off while it waits to connect, since the blue's edge ripples.
    @State private var changingUntil: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isHovering: Bool, isSending: Bool, connection: Connection = .ready, isRefusing: Bool = false) {
        self.isHovering = isHovering
        self.isSending = isSending
        self.connection = connection
        self.isRefusing = isRefusing
        // Blue if it's already connecting when this first shows, which takes a moment each time Frame Drop opens.
        let start = connection == .ready || connection == .connecting ? 1.0 : 0
        _fill = State(initialValue: Ease(start))
        _rise = State(initialValue: Ease(start))
    }

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || (motion == .still && turnStart == nil && changingUntil == nil))) { timeline in
            let now = timeline.date
            Self.drawing(connection == .ready && !reduceMotion ? motion.pose(at: now) : .still,
                         fill: fill.value(at: now), arrowRise: rise.value(at: now),
                         turn: turnStart.map { Self.turn(after: now.timeIntervalSince($0), amount: turnAmount.value(at: now)) } ?? 0,
                         ripple: now.timeIntervalSinceReferenceDate)
        }
        .onChange(of: isRefusing, initial: true) { refusingChanged() }
        .task(id: isRefusing) {
            // Stops once the turning has died down.
            guard !isRefusing, turnStart != nil else { return }
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { turnStart = nil }
        }
        .onChange(of: connection, initial: true) { connectionChanged() }
        .task(id: changingUntil) {
            guard let end = changingUntil, end != .distantFuture else { return }
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            if !Task.isCancelled { changingUntil = nil }
        }
        .onChange(of: isSending, initial: true) { update() }
        .onChange(of: isHovering) { update() }
        .onChange(of: connection) { update() }
        .task(id: motion) {
            guard let end = motion.end else { return }
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            motion = motion.afterEnd
            update()
        }
    }

    private func update() {
        motion = motion.updated(isHovering: isHovering && connection == .ready, isSending: isSending, now: Date())
    }

    private func refusingChanged() {
        guard !reduceMotion else { return }
        let now = Date()
        if isRefusing {
            if turnStart == nil {
                // The first shake eases in by itself.
                turnStart = now
                turnAmount = Ease(1)
            } else {
                // Held over it again before the last one died away: carries on from there.
                turnAmount.head(to: 1, seconds: 0.1, now: now)
            }
        } else if turnStart != nil {
            turnAmount.head(to: 0, seconds: 0.12, now: now)
        }
    }

    /// Only ever moves forward while connecting, so a quick reconnect while it's blue leaves it blue.
    /// Going offline turns it red straight away.
    private func connectionChanged() {
        let now = Date()
        if reduceMotion {
            fill = Ease(connection == .ready ? 1 : 0)
            rise = fill
            return
        }
        switch connection {
        case .offline:
            fill = Ease(0)
            rise = Ease(0)
            changingUntil = nil
        case .waitingForNetwork, .connecting:
            // Most of the way while it waits, since how long that takes isn't known. The rest once it's ready.
            let target = connection == .waitingForNetwork ? 0.7 : 0.85
            guard fill.target < target else { return }
            fill.head(to: target, seconds: connection == .waitingForNetwork ? 1 : 0.2, now: now)
            // The arrow starts to come up as it connects.
            if connection == .connecting { rise.head(to: 0.35, seconds: 0.15, now: now) }
            changingUntil = .distantFuture
        case .ready:
            guard fill.target < 1 || rise.target < 1 else { return }
            fill.head(to: 1, seconds: 0.15, now: now)
            rise.head(to: 1, seconds: Self.riseLength, bounces: true, now: now)
            changingUntil = now.addingTimeInterval(0.9)
        }
    }

    static let riseLength = 0.55, turnAngle = 16.0, shakeLength = 0.95, shakePause = 0.6

    /// How far the headset has turned, in degrees, `time` seconds after something was held over it: a shake
    /// (left, right, left and back to the middle, dying away a little), a pause facing forward, and again.
    /// `amount` from 0 to 1 is how much of it shows.
    static func turn(after time: TimeInterval, amount: Double) -> Double {
        let t = max(0, time).truncatingRemainder(dividingBy: shakeLength + shakePause)
        guard t > 0, t < shakeLength else { return 0 }
        let p = t / shakeLength
        return amount * turnAngle * sin(3 * .pi * p) * (1 - 0.35 * p) * UnitCurve.easeInOut.value(at: min(1, p * 6))
    }

    /// A value on its way somewhere: slowing as it gets close, or overshooting a little and settling back.
    struct Ease: Equatable {
        var from: Double, target: Double, since: Date, seconds: Double, bounces: Bool

        init(_ value: Double) { self.init(from: value, target: value, since: .distantPast, seconds: 1, bounces: false) }
        init(from: Double, target: Double, since: Date, seconds: Double, bounces: Bool) {
            (self.from, self.target, self.since, self.seconds, self.bounces) = (from, target, since, seconds, bounces)
        }

        func value(at now: Date) -> Double {
            let time = max(0, now.timeIntervalSince(since))
            guard bounces else { return target + (from - target) * exp(-time / seconds) }
            // Eases out past the target by about 5%, then back.
            let p = min(1, time / seconds) - 1, back = 1.2
            return from + (target - from) * (1 + (back + 1) * p * p * p + back * p * p)
        }

        mutating func head(to target: Double, seconds: Double, bounces: Bool = false, now: Date) {
            self = Ease(from: value(at: now), target: target, since: now, seconds: seconds, bounces: bounces)
        }
    }

    /// What the icon is doing. Each change picks up from wherever the arrow is, so it never jumps.
    enum Motion: Equatable {
        case still
        case hovering(since: Date)
        case sending(since: Date)
        /// Nothing left to send: let the current loop play out.
        case finishing(since: Date, until: Date)
        case settling(from: Pose, since: Date)

        static let loop = 1.5, bob = 0.8, settle = 0.35

        func pose(at now: Date) -> Pose {
            switch self {
            case .still:
                return .still
            case .hovering(let start):
                let time = max(0, now.timeIntervalSince(start)) / Self.bob
                return Pose(arrowOffset: -60 * (1 - cos(2 * .pi * time)) / 2)
            case .sending(let start), .finishing(let start, _):
                let time = max(0, now.timeIntervalSince(start)) / Self.loop
                return Pose(loopProgress: time.truncatingRemainder(dividingBy: 1))
            case .settling(let from, let start):
                let left = 1 - UnitCurve.easeOut.value(at: min(1, max(0, now.timeIntervalSince(start)) / Self.settle))
                return Pose(arrowOffset: from.arrowOffset * left,
                            arrowOpacity: 1 - (1 - from.arrowOpacity) * left,
                            headsetOffset: from.headsetOffset * left,
                            squint: from.squint * left)
            }
        }

        func updated(isHovering: Bool, isSending: Bool, now: Date) -> Motion {
            switch self {
            case .sending(let start) where !isSending:
                let loops = max(1, (now.timeIntervalSince(start) / Self.loop).rounded(.up))
                return .finishing(since: start, until: start.addingTimeInterval(loops * Self.loop))
            case .finishing(let start, _) where isSending:
                return .sending(since: start)
            case .still, .hovering, .settling:
                if isSending {
                    // Join the loop at the point where its arrow is level with this one.
                    let progress = Pose.loopProgress(whenArrowIsAt: pose(at: now).arrowOffset)
                    return .sending(since: now.addingTimeInterval(-progress * Self.loop))
                }
                if case .hovering = self, !isHovering { return .settling(from: pose(at: now), since: now) }
                if self == .still, isHovering { return .hovering(since: now) }
                return self
            default:
                return self
            }
        }

        var end: Date? {
            switch self {
            case .finishing(_, let until): until
            case .settling(_, let start): start.addingTimeInterval(Self.settle)
            default: nil
            }
        }

        var afterEnd: Motion {
            // The loop ends with the arrow inside the headset, so bring in a new one from the top.
            if case .finishing(_, let until) = self { return .settling(from: Pose(loopProgress: 0), since: until) }
            return .still
        }
    }

    /// Where everything is at one moment.
    struct Pose: Equatable {
        var arrowOffset = 0.0
        var arrowOpacity = 1.0
        var headsetOffset = 0.0
        /// How far the lower cameras have closed, like eyes: 0 is round, half is flat, and 1 is a smile.
        var squint = 0.0
        static let still = Pose()
    }

    /// The front of a Steam Frame and its half-circle nose, without the cameras.
    /// Filled even-odd, so overlapping shapes cut holes in each other.
    static let headset: Path = {
        func point(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
        var path = Path()
        path.move(to: point(512, 558))
        path.addCurve(to: point(330, 578), control1: point(430, 558), control2: point(372, 562))
        path.addCurve(to: point(225, 704), control1: point(262, 604), control2: point(225, 650))
        path.addCurve(to: point(354, 824), control1: point(225, 772), control2: point(282, 824))
        path.addCurve(to: point(452, 800), control1: point(396, 824), control2: point(420, 800))
        path.addLine(to: point(572, 800))
        path.addCurve(to: point(670, 824), control1: point(604, 800), control2: point(628, 824))
        path.addCurve(to: point(799, 704), control1: point(742, 824), control2: point(799, 772))
        path.addCurve(to: point(694, 578), control1: point(799, 650), control2: point(762, 604))
        path.addCurve(to: point(512, 558), control1: point(652, 562), control2: point(594, 558))
        path.closeSubpath()
        // The top half of this cuts into the headset and the bottom half hangs below it.
        path.addEllipse(in: CGRect(x: 452, y: 736, width: 120, height: 128))
        return path
    }()

    /// Where a point on the front of the headset ends up when it's turned by `degrees`, as if the front were part
    /// of a cylinder: the middle swings across the most, and the outline hardly moves.
    /// Also how much narrower things there look.
    private static func turned(_ x: Double, by degrees: Double) -> (x: Double, squeeze: Double) {
        guard degrees != 0 else { return (x, 1) }
        let radius = 330.0, theta = degrees * .pi / 180
        let phi = asin(min(1, max(-1, (x - 512) / radius)))
        return (512 + radius * sin(phi + theta), cos(phi + theta) / cos(phi))
    }

    private static func headset(turnedBy degrees: Double) -> Path {
        guard degrees != 0 else { return headset }
        func turn(_ point: CGPoint) -> CGPoint { CGPoint(x: turned(point.x, by: degrees).x, y: point.y) }
        var path = Path()
        headset.forEach { element in
            switch element {
            case .move(let to): path.move(to: turn(to))
            case .line(let to): path.addLine(to: turn(to))
            case .quadCurve(let to, let control): path.addQuadCurve(to: turn(to), control: turn(control))
            case .curve(let to, let one, let two): path.addCurve(to: turn(to), control1: turn(one), control2: turn(two))
            case .closeSubpath: path.closeSubpath()
            }
        }
        return path
    }

    private static func drawHeadset(in context: GraphicsContext, squint: Double, turn: Double) {
        let cameras = [312.0, 712].map { turned($0, by: turn) }, outline = headset(turnedBy: turn)
        guard squint > 0.5 else {
            // Round, or on the way to flat.
            let closed = squint * 2, width = 21 + 9 * closed, height = 21 - 12.5 * closed
            var path = outline
            for camera in cameras {
                let w = width * camera.squeeze
                path.addEllipse(in: CGRect(x: camera.x - w, y: 756 + 11 * closed - height, width: w * 2, height: height * 2))
            }
            return context.fill(path, with: .color(.white), style: FillStyle(eoFill: true))
        }
        // Flat, curving up into a smile. These are lines, so they're erased from the finished shape.
        let smile = squint * 2 - 1, width = 21.5 + 7.5 * smile
        context.drawLayer { layer in
            layer.fill(outline, with: .color(.white), style: FillStyle(eoFill: true))
            layer.blendMode = .destinationOut
            for camera in cameras {
                let w = width * camera.squeeze
                var line = Path()
                line.move(to: CGPoint(x: camera.x - w, y: 767))
                line.addQuadCurve(to: CGPoint(x: camera.x + w, y: 767), control: CGPoint(x: camera.x, y: 767 - 44 * smile))
                layer.stroke(line, with: .color(.black), style: StrokeStyle(lineWidth: 17, lineCap: .round))
            }
        }
    }

    static let red = [Color(red: 0.88, green: 0.22, blue: 0.20), Color(red: 0.50, green: 0.07, blue: 0.08)]
    static let blue = [Color(red: 0.16, green: 0.45, blue: 0.90), Color(red: 0.07, green: 0.20, blue: 0.48)]

    /// `fill` is how much is blue, rising from the bottom over red. `arrowRise` is 0 with the arrow hidden behind
    /// the headset and 1 in its place. `turn` is how far the headset's head is turned, in degrees.
    /// `ripple` moves the edge of the blue along.
    static func drawing(_ pose: Pose, fill: Double = 1, arrowRise: Double = 1, turn: Double = 0, ripple: Double = 0) -> some View {
        Canvas { context, size in
            let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
            context.scaleBy(x: size.width / tile.width, y: size.height / tile.height)
            context.translateBy(x: -tile.minX, y: -tile.minY)
            let shape = Path(roundedRect: tile, cornerRadius: 185, style: .circular)
            context.clip(to: shape)
            let top = CGPoint(x: 512, y: tile.minY), bottom = CGPoint(x: 512, y: tile.maxY)
            let isBlue = fill > 0.995
            context.fill(shape, with: .linearGradient(Gradient(colors: isBlue ? blue : red), startPoint: top, endPoint: bottom))
            if !isBlue && fill > 0 {
                // From below the bottom to above the top, with a gentle ripple along its edge.
                let level = tile.maxY + 30 - (tile.height + 60) * fill
                var water = Path()
                water.move(to: CGPoint(x: tile.minX, y: tile.maxY))
                for x in stride(from: tile.minX, through: tile.maxX, by: 8) {
                    water.addLine(to: CGPoint(x: x, y: level + 14 * sin(x / 70 + ripple * 2.4)))
                }
                water.addLine(to: CGPoint(x: tile.maxX, y: tile.maxY))
                water.closeSubpath()
                context.fill(water, with: .linearGradient(Gradient(colors: blue), startPoint: top, endPoint: bottom))
            }

            // Leaves equal space above the arrow and below the nose.
            context.translateBy(x: 0, y: -32)
            let lines = StrokeStyle(lineWidth: 70, lineCap: .round, lineJoin: .round)

            // The X floats up and away like a balloon as the blue rises, swaying and fading.
            let lift = isBlue ? 1 : min(1, fill / 0.88)
            if lift < 1 {
                var cross = context
                cross.opacity = 1 - UnitCurve.easeInOut.value(at: max(0, (lift - 0.35) / 0.65))
                cross.translateBy(x: 512 + 22 * sin(lift * 2 * .pi * 0.8), y: 377 - 330 * lift)
                cross.rotate(by: .degrees(9 * sin(lift * 2 * .pi * 0.8 + 0.6) - 9 * sin(0.6)))
                cross.scaleBy(x: 1 - 0.18 * lift, y: 1 - 0.18 * lift)
                var x = Path()
                x.move(to: CGPoint(x: -85, y: -85))
                x.addLine(to: CGPoint(x: 85, y: 85))
                x.move(to: CGPoint(x: 85, y: -85))
                x.addLine(to: CGPoint(x: -85, y: 85))
                cross.stroke(x, with: .color(.white), style: StrokeStyle(lineWidth: 70, lineCap: .round))
            }

            if arrowRise > 0 {
                var arrow = context
                arrow.clip(to: Path(CGRect(x: 100, y: 100, width: 824, height: 482)))  // hidden behind the headset
                arrow.opacity = pose.arrowOpacity
                arrow.translateBy(x: 0, y: pose.arrowOffset + 370 * (1 - arrowRise))
                // One path, so the overlapping parts fade evenly.
                var path = Path()
                path.move(to: CGPoint(x: 512, y: 259))
                path.addLine(to: CGPoint(x: 512, y: 494))
                path.move(to: CGPoint(x: 402, y: 384))
                path.addLine(to: CGPoint(x: 512, y: 494))
                path.addLine(to: CGPoint(x: 622, y: 384))
                arrow.stroke(path, with: .color(.white), style: lines)
            }

            context.translateBy(x: 0, y: pose.headsetOffset)
            drawHeadset(in: context, squint: pose.squint, turn: turn)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

extension DropIcon.Pose {
    private static let fall = UnitCurve.bezier(startControlPoint: UnitPoint(x: 0.5, y: 0), endControlPoint: UnitPoint(x: 0.8, y: 0.6))
    private static let fallEnd = 0.58

    /// One loop of sending, from 0 to 1: the arrow falls in from the top, then the headset dips and squints.
    init(loopProgress: Double) {
        arrowOffset = Self.value(at: loopProgress, [(0, -240), (Self.fallEnd, 370)], curve: Self.fall)
        arrowOpacity = Self.value(at: loopProgress, [(0, 0), (0.18, 1)], curve: Self.fall)
        headsetOffset = Self.value(at: loopProgress, [(0.46, 0), (0.58, 30), (0.74, -8), (0.86, 0)], curve: .easeOut)
        squint = Self.value(at: loopProgress, [(0.46, 0), (0.53, 1), (0.63, 1), (0.73, 0)], curve: .easeInOut)
    }

    /// The arrow only moves down during the fall, so halving the range finds the moment it passes `offset`.
    static func loopProgress(whenArrowIsAt offset: Double) -> Double {
        var low = 0.0, high = fallEnd
        for _ in 0..<30 {
            let middle = (low + high) / 2
            if Self(loopProgress: middle).arrowOffset < offset { low = middle } else { high = middle }
        }
        return low
    }

    private static func value(at time: Double, _ keys: [(time: Double, value: Double)], curve: UnitCurve) -> Double {
        for (from, to) in zip(keys, keys.dropFirst()) where time < to.time {
            let part = max(0, (time - from.time) / (to.time - from.time))
            return from.value + (to.value - from.value) * curve.value(at: part)
        }
        return keys.last?.value ?? 0
    }
}
