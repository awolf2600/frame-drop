import SwiftUI

/// The app icon, drawn live so it can move. It sits still until a file is held over the window, when the
/// arrow bobs, and while files are sending the arrow keeps dropping into the headset, which squints happily.
/// Drawn in the app icon's 1024-point space, with y pointing down. make-icon.swift uses this drawing too.
struct DropIcon: View {
    var isHovering: Bool
    var isSending: Bool
    @State private var motion = Motion.still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: motion == .still || reduceMotion)) { timeline in
            Self.drawing(reduceMotion ? .still : motion.pose(at: timeline.date))
        }
        .onChange(of: isSending, initial: true) { update() }
        .onChange(of: isHovering) { update() }
        .task(id: motion) {
            guard let end = motion.end else { return }
            try? await Task.sleep(for: .seconds(max(0, end.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            motion = motion.afterEnd
            update()
        }
    }

    private func update() {
        motion = motion.updated(isHovering: isHovering, isSending: isSending, now: Date())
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

    private static func drawHeadset(in context: GraphicsContext, squint: Double) {
        let cameras = [312.0, 712]
        guard squint > 0.5 else {
            // Round, or on the way to flat.
            let closed = squint * 2, width = 21 + 9 * closed, height = 21 - 12.5 * closed
            var path = headset
            for x in cameras {
                path.addEllipse(in: CGRect(x: x - width, y: 756 + 11 * closed - height, width: width * 2, height: height * 2))
            }
            return context.fill(path, with: .color(.white), style: FillStyle(eoFill: true))
        }
        // Flat, curving up into a smile. These are lines, so they're erased from the finished shape.
        let smile = squint * 2 - 1, width = 21.5 + 7.5 * smile
        context.drawLayer { layer in
            layer.fill(headset, with: .color(.white), style: FillStyle(eoFill: true))
            layer.blendMode = .destinationOut
            for x in cameras {
                var line = Path()
                line.move(to: CGPoint(x: x - width, y: 767))
                line.addQuadCurve(to: CGPoint(x: x + width, y: 767), control: CGPoint(x: x, y: 767 - 44 * smile))
                layer.stroke(line, with: .color(.black), style: StrokeStyle(lineWidth: 17, lineCap: .round))
            }
        }
    }

    static func drawing(_ pose: Pose) -> some View {
        Canvas { context, size in
            let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
            context.scaleBy(x: size.width / tile.width, y: size.height / tile.height)
            context.translateBy(x: -tile.minX, y: -tile.minY)
            let shape = Path(roundedRect: tile, cornerRadius: 185, style: .circular)
            context.clip(to: shape)
            context.fill(shape, with: .linearGradient(
                Gradient(colors: [Color(red: 0.16, green: 0.45, blue: 0.90), Color(red: 0.07, green: 0.20, blue: 0.48)]),
                startPoint: CGPoint(x: 512, y: tile.minY), endPoint: CGPoint(x: 512, y: tile.maxY)))

            // Leaves equal space above the arrow and below the nose.
            context.translateBy(x: 0, y: -32)

            var arrow = context
            arrow.clip(to: Path(CGRect(x: 100, y: 100, width: 824, height: 482)))  // vanishes into the headset
            arrow.opacity = pose.arrowOpacity
            arrow.translateBy(x: 0, y: pose.arrowOffset)
            // One path, so the overlapping parts fade evenly.
            var lines = Path()
            lines.move(to: CGPoint(x: 512, y: 259))
            lines.addLine(to: CGPoint(x: 512, y: 494))
            lines.move(to: CGPoint(x: 402, y: 384))
            lines.addLine(to: CGPoint(x: 512, y: 494))
            lines.addLine(to: CGPoint(x: 622, y: 384))
            arrow.stroke(lines, with: .color(.white), style: StrokeStyle(lineWidth: 70, lineCap: .round, lineJoin: .round))

            context.translateBy(x: 0, y: pose.headsetOffset)
            drawHeadset(in: context, squint: pose.squint)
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
