import SwiftUI

enum GuardianMood: CaseIterable {
    case asleep
    case watching
    case shy
    case happy
    case worried
    case alarmed
    case searching
    case waving
    case defending
    case ducking
    case blocking
}

struct GuardianPose {
    enum Tint { case accent, dim, peach, red }
    enum Accessory { case none, zzz, sparkles, drop, exclaim, signal, hello }

    struct Mouth {
        var width: CGFloat
        var top: CGFloat
        var bottom: CGFloat
    }

    struct Shield {
        var center: CGPoint
        var scale: CGFloat = 1
        var angle: Double = 0
    }

    var tint: Tint = .accent
    /// 1 shows the round eye, 0 shows the closed-eye arc.
    var eyeOpen: CGFloat = 1
    /// Closed-eye arc: positive arches up (smiling), negative hangs down (sleeping).
    var eyeArc: CGFloat = 0
    var eyeScale: CGFloat = 1
    var gaze: CGSize = .zero
    /// Degrees the inner brow ends rise. Brows are hidden at 0.
    var browTilt: Double = 0
    var blush: Double = 0.45
    var mouth: Mouth
    var leftHand = CGPoint(x: 17, y: 64)
    var rightHand = CGPoint(x: 83, y: 64)
    var lean: Double = 0
    var squash: CGFloat = 1
    var accessory: Accessory = .none
    var shield: Shield?
}

extension GuardianMood {
    var pose: GuardianPose {
        switch self {
        case .asleep:
            GuardianPose(tint: .dim, eyeOpen: 0, eyeArc: -1, blush: 0.25,
                         mouth: .init(width: 2.2, top: -1.6, bottom: 1.6),
                         leftHand: CGPoint(x: 19, y: 70), rightHand: CGPoint(x: 81, y: 70),
                         squash: 0.9, accessory: .zzz)
        case .watching:
            GuardianPose(mouth: .init(width: 5, top: 3, bottom: 3))
        case .shy:
            GuardianPose(eyeOpen: 0, eyeArc: 0.6, blush: 0.9,
                         mouth: .init(width: 3.5, top: 2, bottom: 2),
                         leftHand: CGPoint(x: 37.5, y: 46), rightHand: CGPoint(x: 62.5, y: 46))
        case .happy:
            GuardianPose(eyeOpen: 0, eyeArc: 1, blush: 0.7,
                         mouth: .init(width: 6.5, top: 0.5, bottom: 7.5),
                         leftHand: CGPoint(x: 12, y: 50), rightHand: CGPoint(x: 88, y: 50),
                         accessory: .sparkles)
        case .worried:
            GuardianPose(tint: .peach, gaze: CGSize(width: 0, height: 1.5), browTilt: 20, blush: 0.2,
                         mouth: .init(width: 5, top: -3, bottom: -3),
                         leftHand: CGPoint(x: 30, y: 70), rightHand: CGPoint(x: 70, y: 70),
                         accessory: .drop)
        case .alarmed:
            GuardianPose(tint: .red, eyeScale: 1.3, browTilt: 26, blush: 0,
                         mouth: .init(width: 4, top: -4.5, bottom: 4.5),
                         leftHand: CGPoint(x: 11, y: 38), rightHand: CGPoint(x: 89, y: 38),
                         accessory: .exclaim)
        case .searching:
            GuardianPose(gaze: CGSize(width: 5, height: -2.5),
                         mouth: .init(width: 2.4, top: -2.4, bottom: 2.4),
                         lean: 5, accessory: .signal)
        case .waving:
            GuardianPose(blush: 0.6,
                         mouth: .init(width: 6, top: 0.5, bottom: 6.5),
                         rightHand: CGPoint(x: 87, y: 33),
                         lean: -5, accessory: .hello)
        case .defending:
            GuardianPose(browTilt: -14, blush: 0.6,
                         mouth: .init(width: 4, top: -1.5, bottom: -1.5),
                         leftHand: CGPoint(x: 27, y: 71), rightHand: CGPoint(x: 73, y: 71),
                         shield: .init(center: CGPoint(x: 50, y: 76), angle: -4))
        case .ducking:
            GuardianPose(eyeOpen: 0, eyeArc: 0.6, blush: 0.9,
                         mouth: .init(width: 3.5, top: 2, bottom: 2),
                         leftHand: CGPoint(x: 25, y: 56), rightHand: CGPoint(x: 75, y: 56),
                         squash: 0.94,
                         shield: .init(center: CGPoint(x: 50, y: 59), scale: 1.08))
        case .blocking:
            GuardianPose(eyeScale: 1.12, gaze: CGSize(width: 0, height: -3), browTilt: -24, blush: 0.3,
                         mouth: .init(width: 4, top: -2, bottom: -2),
                         leftHand: CGPoint(x: 21, y: 68), rightHand: CGPoint(x: 79, y: 68),
                         squash: 1.05,
                         shield: .init(center: CGPoint(x: 50, y: 73), scale: 1.16))
        }
    }
}

extension EnvironmentValues {
    /// Freezes blinking and breathing, for snapshots and static renders.
    @Entry var guardianIsStill = false
}

struct GuardianView: View {
    let mood: GuardianMood
    var size: CGFloat = 120

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.guardianIsStill) private var isStill
    @State private var isBlinking = false
    @State private var isInhaling = false

    private static let ink = Color(.displayP3, red: 0.27, green: 0.09, blue: 0.26)
    private static let eyeY: CGFloat = 46
    private static let eyeSpread: CGFloat = 11.5

    private var idles: Bool { !reduceMotion && !isStill }

    var body: some View {
        let pose = mood.pose
        let tint = color(for: pose.tint)

        ZStack {
            Ellipse()
                .fill(.black.opacity(colorScheme == .dark ? 0.4 : 0.12))
                .frame(width: isInhaling ? 38 : 44, height: 6)
                .position(x: 50, y: 95)

            ZStack {
                GhostBody()
                    .fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.5), tint],
                                         startPoint: .top, endPoint: .bottom))
                Ellipse()
                    .fill(.white.opacity(0.35))
                    .frame(width: 16, height: 9)
                    .rotationEffect(.degrees(-32))
                    .position(x: 34, y: 24)
                Keyhole()
                    .fill(.white.opacity(0.8))
                    .frame(width: 7, height: 10)
                    .position(x: 50, y: 75)
                face(pose)
                shield(pose.shield)
                hand(tint).rotationEffect(.degrees(-22)).position(pose.leftHand)
                hand(tint).rotationEffect(.degrees(22)).position(pose.rightHand)
            }
            .scaleEffect(x: 2 - pose.squash, y: pose.squash * (isInhaling ? 1.02 : 1), anchor: .bottom)
            .rotationEffect(.degrees(pose.lean), anchor: .bottom)
            .offset(y: isInhaling ? -2.5 : 0)

            accessory(pose.accessory, tint: tint)
        }
        .frame(width: 100, height: 100)
        .scaleEffect(size / 100)
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.68),
                   value: mood)
        .task(id: idles) { await idle() }
        .accessibilityHidden(true)
    }

    private func face(_ pose: GuardianPose) -> some View {
        let lidded = pose.eyeOpen * (isBlinking ? 0.08 : 1)
        return ZStack {
            ForEach([-1.0, 1.0], id: \.self) { side in
                let x = 50 + side * Self.eyeSpread
                Ellipse()
                    .fill(.white.opacity(0.9))
                    .frame(width: 2.8, height: 2.8)
                    .offset(x: -1.4, y: -2.6)
                    .frame(width: 8.5, height: 11.5)
                    .background(Ellipse().fill(Self.ink))
                    .scaleEffect(x: pose.eyeScale, y: pose.eyeScale * lidded)
                    .opacity(pose.eyeOpen)
                    .position(x: x + pose.gaze.width, y: Self.eyeY + pose.gaze.height)
                Arc(bend: pose.eyeArc)
                    .stroke(Self.ink, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                    .frame(width: 10, height: 4.5)
                    .opacity(1 - pose.eyeOpen)
                    .position(x: x, y: Self.eyeY + 1)
                Capsule()
                    .fill(Self.ink)
                    .frame(width: 8.5, height: 2.3)
                    .rotationEffect(.degrees(side * pose.browTilt))
                    .opacity(pose.browTilt == 0 ? 0 : 1)
                    .position(x: x, y: Self.eyeY - 11 * pose.eyeScale)
                Ellipse()
                    .fill(Color(.displayP3, red: 1, green: 0.25, blue: 0.5).opacity(pose.blush))
                    .frame(width: 9, height: 5.5)
                    .position(x: 50 + side * 20, y: Self.eyeY + 9)
            }
            MouthShape(width: pose.mouth.width, top: pose.mouth.top, bottom: pose.mouth.bottom)
                .fill(Self.ink)
                .stroke(Self.ink, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                .frame(width: 1, height: 1)
                .position(x: 50 + pose.gaze.width * 0.4, y: 57)
        }
    }

    /// Without a shield it stays in the tree, small and out of sight, so that it comes up and goes down.
    private func shield(_ shield: GuardianPose.Shield?) -> some View {
        let place = shield ?? .init(center: CGPoint(x: 50, y: 92), scale: 0.4, angle: 14)
        let violet = Color(.displayP3, red: 0.5, green: 0.36, blue: 0.9)
        return ZStack {
            ShieldShape()
                .fill(LinearGradient(colors: [violet.mix(with: .white, by: 0.35), violet],
                                     startPoint: .top, endPoint: .bottom))
                .overlay { if idles { glint } }
                .clipShape(ShieldShape())
            ShieldShape()
                .stroke(violet.mix(with: .white, by: 0.75), style: StrokeStyle(lineWidth: 3, lineJoin: .round))
            Keyhole()
                .fill(.white.opacity(0.9))
                .frame(width: 10, height: 15)
                .offset(y: -1)
        }
        .frame(width: 44, height: 42)
        .compositingGroup()
        .shadow(color: Self.ink.opacity(0.3), radius: 2, y: 1)
        .scaleEffect(place.scale)
        .rotationEffect(.degrees(place.angle))
        .opacity(shield == nil ? 0 : 1)
        .position(place.center)
    }

    /// A streak of light that crosses the shield once whenever Bo moves.
    private var glint: some View {
        Rectangle()
            .fill(.white.opacity(0.55))
            .frame(width: 9, height: 80)
            .rotationEffect(.degrees(24))
            .keyframeAnimator(initialValue: -50.0, trigger: mood) { streak, x in
                streak.offset(x: x)
            } keyframes: { _ in
                LinearKeyframe(-50, duration: 0.25)
                CubicKeyframe(50, duration: 0.55)
            }
    }

    private func hand(_ tint: Color) -> some View {
        Ellipse()
            .fill(tint.mix(with: .white, by: 0.55))
            .frame(width: 18, height: 14)
            .shadow(color: Self.ink.opacity(0.3), radius: 1.2, y: 1)
    }

    @ViewBuilder
    private func accessory(_ accessory: GuardianPose.Accessory, tint: Color) -> some View {
        let line = StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)
        Group {
            switch accessory {
            case .none:
                EmptyView()
            case .zzz:
                ZStack {
                    ZLetter().stroke(tint, style: line).frame(width: 9, height: 9).position(x: 78, y: 22)
                    ZLetter().stroke(tint, style: line).frame(width: 6, height: 6).position(x: 90, y: 10)
                }
            case .sparkles:
                ZStack {
                    Sparkle().fill(tint).frame(width: 13, height: 13).position(x: 12, y: 24)
                    Sparkle().fill(tint).frame(width: 16, height: 16).position(x: 88, y: 18)
                    Sparkle().fill(tint).frame(width: 8, height: 8).position(x: 94, y: 36)
                }
            case .drop:
                Drop()
                    .fill(Color(.displayP3, red: 0.45, green: 0.78, blue: 1))
                    .frame(width: 8, height: 12)
                    .position(x: 83, y: 26)
            case .exclaim:
                VStack(spacing: 2.5) {
                    Capsule().frame(width: 5, height: 13)
                    Circle().frame(width: 5, height: 5)
                }
                .foregroundStyle(tint)
                .rotationEffect(.degrees(14))
                .position(x: 88, y: 13)
            case .signal:
                ZStack {
                    ForEach([9.0, 16.0], id: \.self) { radius in
                        Circle()
                            .trim(from: 0, to: 0.22)
                            .stroke(tint, style: line)
                            .frame(width: radius * 2, height: radius * 2)
                            .rotationEffect(.degrees(-85))
                    }
                }
                .position(x: 76, y: 24)
            case .hello:
                ZStack {
                    Capsule().fill(tint).frame(width: 2.6, height: 7).rotationEffect(.degrees(-20)).position(x: 80, y: 19)
                    Capsule().fill(tint).frame(width: 2.6, height: 7).rotationEffect(.degrees(40)).position(x: 97, y: 22)
                }
            }
        }
        .transition(.scale(scale: 0.4).combined(with: .opacity))
    }

    private func color(for tint: GuardianPose.Tint) -> Color {
        let dark = colorScheme == .dark
        return switch tint {
        case .accent: Color(.displayP3, red: 1, green: dark ? 0.573 : 0.439, blue: dark ? 0.918 : 0.837)
        case .dim: dark ? Color(.displayP3, red: 0.52, green: 0.46, blue: 0.66) : Color(.displayP3, red: 0.71, green: 0.63, blue: 0.84)
        case .peach: Color(.displayP3, red: 1, green: dark ? 0.68 : 0.6, blue: dark ? 0.42 : 0.32)
        case .red: Color(.displayP3, red: 1, green: dark ? 0.4 : 0.31, blue: dark ? 0.42 : 0.35)
        }
    }

    private func idle() async {
        withAnimation(idles ? .easeInOut(duration: 2.4).repeatForever(autoreverses: true) : .default) {
            isInhaling = idles
        }
        while idles, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(.random(in: 2.5...5.5)))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.07)) { isBlinking = true }
            try? await Task.sleep(for: .seconds(0.13))
            withAnimation(.easeOut(duration: 0.12)) { isBlinking = false }
        }
        isBlinking = false
    }
}

private struct GhostBody: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 18, y: 48))
        path.addCurve(to: CGPoint(x: 50, y: 12), control1: CGPoint(x: 18, y: 27), control2: CGPoint(x: 31, y: 12))
        path.addCurve(to: CGPoint(x: 82, y: 48), control1: CGPoint(x: 69, y: 12), control2: CGPoint(x: 82, y: 27))
        path.addLine(to: CGPoint(x: 82, y: 81))
        let scallop: CGFloat = 64.0 / 3
        for index in 1...3 {
            let end = 82 - scallop * CGFloat(index)
            path.addCurve(to: CGPoint(x: end, y: 81),
                          control1: CGPoint(x: end + scallop, y: 92),
                          control2: CGPoint(x: end, y: 92))
        }
        path.closeSubpath()
        return path
    }
}

private struct Keyhole: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.width))
        path.move(to: CGPoint(x: rect.midX - rect.width * 0.16, y: rect.minY + rect.width * 0.7))
        path.addLine(to: CGPoint(x: rect.midX + rect.width * 0.16, y: rect.minY + rect.width * 0.7))
        path.addLine(to: CGPoint(x: rect.midX + rect.width * 0.34, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX - rect.width * 0.34, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct ShieldShape: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        path.move(to: point(0.5, 0))
        path.addQuadCurve(to: point(1, 0.1), control: point(0.75, 0.12))
        path.addCurve(to: point(0.5, 1), control1: point(1.02, 0.6), control2: point(0.86, 0.86))
        path.addCurve(to: point(0, 0.1), control1: point(0.14, 0.86), control2: point(-0.02, 0.6))
        path.addQuadCurve(to: point(0.5, 0), control: point(0.25, 0.12))
        path.closeSubpath()
        return path
    }
}

private struct Arc: Shape {
    var bend: CGFloat
    var animatableData: CGFloat {
        get { bend }
        set { bend = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let y = rect.midY + bend * rect.height / 2
        path.move(to: CGPoint(x: rect.minX, y: y))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: y),
                          control: CGPoint(x: rect.midX, y: y - bend * rect.height * 2))
        return path
    }
}

private struct MouthShape: Shape {
    var width: CGFloat
    var top: CGFloat
    var bottom: CGFloat
    var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(width, AnimatablePair(top, bottom)) }
        set { (width, top, bottom) = (newValue.first, newValue.second.first, newValue.second.second) }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let left = CGPoint(x: rect.midX - width, y: rect.midY)
        let right = CGPoint(x: rect.midX + width, y: rect.midY)
        path.move(to: left)
        func lip(_ depth: CGFloat) -> CGSize { CGSize(width: 0, height: depth * 4 / 3) }
        path.addCurve(to: right, control1: left + lip(top), control2: right + lip(top))
        path.addCurve(to: left, control1: right + lip(bottom), control2: left + lip(bottom))
        return path
    }
}

private struct ZLetter: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        return path
    }
}

private struct Sparkle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let tips = [CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
                    CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)]
        path.move(to: tips[3])
        for tip in tips {
            path.addQuadCurve(to: tip, control: center)
        }
        return path
    }
}

private struct Drop: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.maxY),
                      control1: CGPoint(x: rect.maxX + rect.width * 0.2, y: rect.midY),
                      control2: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                      control1: CGPoint(x: rect.minX, y: rect.maxY),
                      control2: CGPoint(x: rect.minX - rect.width * 0.2, y: rect.midY))
        return path
    }
}

private func + (point: CGPoint, offset: CGSize) -> CGPoint {
    CGPoint(x: point.x + offset.width, y: point.y + offset.height)
}
