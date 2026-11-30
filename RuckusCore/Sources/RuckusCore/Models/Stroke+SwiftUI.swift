#if canImport(SwiftUI)
import SwiftUI

extension Color {
    /// "#RRGGBB" (or "RRGGBB"); anything else is black.
    public init(hex: String) {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = digits.count == 6 ? UInt32(digits, radix: 16) ?? 0 : 0
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// Draws strokes (normalized points and widths) into a SwiftUI `Canvas`. Shared by the
/// phone's drawing pad and the TV, so both show the same picture.
public enum StrokeRenderer {
    public static func draw(_ strokes: [Stroke], in context: GraphicsContext, size: CGSize) {
        for stroke in strokes {
            draw(stroke, in: context, size: size)
        }
    }

    public static func draw(_ stroke: Stroke, in context: GraphicsContext, size: CGSize) {
        guard let first = stroke.points.first else { return }
        let color = Color(hex: stroke.color)
        let width = max(1, stroke.width * size.width)
        func point(_ p: StrokePoint) -> CGPoint {
            CGPoint(x: p.x * size.width, y: p.y * size.height)
        }
        if stroke.points.count == 1 {
            // A tap: a dot as wide as the pen.
            let center = point(first)
            let dot = CGRect(x: center.x - width / 2, y: center.y - width / 2, width: width, height: width)
            context.fill(Path(ellipseIn: dot), with: .color(color))
            return
        }
        // Curves through the midpoints between samples smooth out the corners.
        var path = Path()
        path.move(to: point(first))
        for index in 1..<stroke.points.count {
            let previous = point(stroke.points[index - 1])
            let current = point(stroke.points[index])
            let mid = CGPoint(x: (previous.x + current.x) / 2, y: (previous.y + current.y) / 2)
            path.addQuadCurve(to: mid, control: previous)
        }
        path.addLine(to: point(stroke.points[stroke.points.count - 1]))
        context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }
}
#endif
