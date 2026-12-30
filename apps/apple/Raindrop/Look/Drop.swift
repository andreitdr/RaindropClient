import SwiftUI

/// A shape between a circle (`amount` 0) and the drop from the app's icon (1): a raindrop that is also a speech bubble,
/// its tail at the lower right. Only servers are drops, and only the one being looked at is a whole one.
///
/// The same path as `DROP` in `tool/icons/make_svgs.py`, on its 1024 canvas; change them together.
struct DropShape: Shape {
    var amount: CGFloat = 1

    static let bounds = CGRect(x: 276, y: 150, width: 472, height: 712)

    var animatableData: CGFloat {
        get { amount }
        set { amount = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        // A drop as tall as the circle has much less to it, so it stands a little taller to look the same size.
        let scale = 2.28 * radius / Self.bounds.height

        // Every point of the drop has one on the circle it grows out of: x and y on the icon's canvas, and the angle
        // clockwise from the bottom, with a handle along the circle from there.
        func at(_ x: CGFloat, _ y: CGFloat, _ angle: CGFloat, _ handle: CGFloat = 0) -> CGPoint {
            let (sine, cosine) = (sin(angle), cos(angle))
            let round = CGPoint(x: (sine + cosine * handle) * radius, y: (cosine - sine * handle) * radius)
            let drop = CGPoint(x: (x - Self.bounds.midX) * scale, y: (y - Self.bounds.midY) * scale)
            return CGPoint(
                x: rect.midX + round.x + (drop.x - round.x) * amount,
                y: rect.midY + round.y + (drop.y - round.y) * amount
            )
        }

        let half = CGFloat.pi / 2, whole = CGFloat.pi
        let quarter: CGFloat = 0.5523 // The handle of a quarter circle.
        // Where the tail leaves the drop and comes back to it.
        let out: CGFloat = 0.44, back: CGFloat = 0.91
        let toTail = 4 / 3 * tan(out / 4), toSide = 4 / 3 * tan((half - back) / 4)

        var path = Path()
        func curve(_ first: CGPoint, _ second: CGPoint, _ end: CGPoint) {
            path.addCurve(to: end, control1: first, control2: second)
        }
        path.move(to: at(512, 150, whole))
        curve(at(452, 250, whole, quarter), at(276, 420, -half, -quarter), at(276, 600, -half))
        curve(at(276, 730, -half, quarter), at(381, 836, 0, -quarter), at(512, 836, 0))
        curve(at(548, 836, 0, toTail), at(582, 828, out, -toTail), at(612, 814, out))
        path.addLine(to: at(728, 862, (out + back) / 2))
        path.addLine(to: at(702, 748, back))
        curve(at(731, 707, back, toSide), at(748, 656, half, -toSide), at(748, 600, half))
        curve(at(748, 420, half, quarter), at(572, 250, whole, -quarter), at(512, 150, whole))
        path.closeSubpath()
        return path
    }
}

/// The app's mark, with its three dots.
struct DropMark: View {
    var size: CGFloat = 72
    @Environment(\.colors) private var colors

    var body: some View {
        // The shape makes itself that much larger than a circle would be.
        let circle = size / 1.14, scale = size / DropShape.bounds.height
        ZStack {
            DropShape().fill(colors.accent).frame(width: circle, height: circle)
            HStack(spacing: 12 * scale) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().frame(width: 80 * scale, height: 80 * scale)
                }
            }
            .foregroundStyle(colors.onAccent)
            .offset(y: (610 - DropShape.bounds.midY) * scale)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The mark landing, once, when it first shows: it falls the last of its way and the ground ripples under it. Already
/// landed where the system asks for less motion.
struct FallingDrop: View {
    var size: CGFloat = 88
    @Environment(\.colors) private var colors
    @Environment(\.accessibilityReduceMotion) private var isCalm
    @State private var fallen: CGFloat = 0
    @State private var spread: CGFloat = 0

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(1..<4) { ring in
                let width = size * 2.2 * CGFloat(ring) / 3 * spread
                // Seen at a slant, as on water.
                Ellipse()
                    .stroke(colors.accent.opacity(0.5 - Double(ring) * 0.12), lineWidth: max(1, 2.4 - CGFloat(ring) / 2))
                    .frame(width: width, height: width * 0.22)
                    .position(x: size * 1.1, y: size * 1.35 * 0.78)
            }
            DropMark(size: size)
                .opacity(fallen)
                .offset(y: -size * 0.8 * (1 - fallen))
        }
        .frame(width: size * 2.2, height: size * 1.35)
        .accessibilityHidden(true)
        .onAppear {
            guard !isCalm else { return (fallen, spread) = (1, 1) }
            withAnimation(.easeIn(duration: 0.45)) { fallen = 1 }
            withAnimation(.easeOut(duration: 1.08).delay(0.42)) { spread = 1 }
        }
    }
}
