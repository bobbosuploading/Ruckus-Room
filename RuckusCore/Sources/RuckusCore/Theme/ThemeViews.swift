#if canImport(SwiftUI)
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// Building blocks for themed screens on the TV and the phones. Minigames should use these
// instead of their own colors so everything keeps one look.

/// Full-screen themed background: gradient, a soft glow at the top, and (unless Reduce
/// Motion is on) a few slowly drifting confetti bits around the edges.
public struct ThemeBackground: View {
    var decorations: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(decorations: Bool = true) {
        self.decorations = decorations
    }

    public var body: some View {
        let theme = RuckusTheme.current
        ZStack {
            LinearGradient(
                colors: [theme.backgroundTop, theme.backgroundBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            GeometryReader { proxy in
                RadialGradient(
                    colors: [theme.backgroundGlow.opacity(0.9), theme.backgroundGlow.opacity(0)],
                    center: .top,
                    startRadius: 0,
                    endRadius: max(proxy.size.width, proxy.size.height) * 0.6
                )
            }
            if decorations {
                DriftingConfetti(animated: !reduceMotion)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Confetti bits that drift slowly along the edges, staying clear of the middle of the screen.
private struct DriftingConfetti: View {
    let animated: Bool
    private let bits = ConfettiParticle.edgeDecorations(count: 36, seed: 7)

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !animated)) { timeline in
            let t = animated ? timeline.date.timeIntervalSinceReferenceDate : 0
            Canvas { context, size in
                let colors = RuckusTheme.current.confetti
                let scale = max(size.width, size.height) / 1920
                for bit in bits {
                    let bob = sin(t * bit.speed + bit.phase)
                    let x = bit.x * size.width + bob * 10 * scale
                    let y = bit.y * size.height + cos(t * bit.speed * 0.8 + bit.phase) * 14 * scale
                    let angle = Angle.degrees(bit.spin + t * bit.speed * 25)
                    var c = context
                    c.opacity = 0.75
                    c.translateBy(x: x, y: y)
                    c.rotate(by: angle)
                    bit.draw(in: c, size: bit.size * scale, color: colors[bit.colorIndex % colors.count])
                }
            }
        }
    }
}

/// A burst of confetti from the top of its frame each time `trigger` changes. Put it in an
/// overlay over the whole screen; it ignores touches and focus.
public struct ConfettiBurst<Trigger: Equatable>: View {
    let trigger: Trigger
    var count: Int
    var duration: TimeInterval
    @State private var start: Date?
    @State private var seed: UInt64 = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(trigger: Trigger, count: Int = 140, duration: TimeInterval = 3.2) {
        self.trigger = trigger
        self.count = count
        self.duration = duration
    }

    public var body: some View {
        Group {
            if let start, !reduceMotion {
                let particles = ConfettiParticle.burst(count: count, seed: seed)
                TimelineView(.animation) { timeline in
                    let elapsed = timeline.date.timeIntervalSince(start)
                    Canvas { context, size in
                        let colors = RuckusTheme.current.confetti
                        let scale = max(size.width, size.height) / 1920
                        for p in particles {
                            guard let state = p.position(at: elapsed, duration: duration) else { continue }
                            var c = context
                            c.opacity = state.opacity
                            c.translateBy(x: state.x * size.width, y: state.y * size.height)
                            c.rotate(by: .degrees(state.rotation))
                            // Flip around one axis so pieces look like they tumble.
                            c.scaleBy(x: 1, y: max(0.15, abs(cos(elapsed * p.speed * 3 + p.phase))))
                            p.draw(in: c, size: p.size * scale, color: colors[p.colorIndex % colors.count])
                        }
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) {
            seed &+= 1
            start = .now
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(duration))
                if let started = start, Date.now.timeIntervalSince(started) >= duration - 0.05 {
                    start = nil
                }
            }
        }
    }
}

extension ConfettiParticle {
    func draw(in context: GraphicsContext, size: Double, color: Color) {
        let rect: CGRect
        let path: Path
        switch shape {
        case .dot:
            rect = CGRect(x: -size / 2, y: -size / 2, width: size, height: size)
            path = Path(ellipseIn: rect)
        case .square:
            rect = CGRect(x: -size / 2, y: -size / 2, width: size, height: size)
            path = Path(roundedRect: rect, cornerRadius: size * 0.15)
        case .strip:
            rect = CGRect(x: -size, y: -size * 0.3, width: size * 2, height: size * 0.6)
            path = Path(roundedRect: rect, cornerRadius: size * 0.3)
        }
        context.fill(path, with: .color(color))
    }
}

// MARK: - Text

/// The big title look: heavy rounded type with the theme's glow, outline or gold.
public struct RuckusTitle: View {
    let text: String
    let size: CGFloat
    var color: Color?
    var tilt: Bool

    public init(_ text: String, size: CGFloat, color: Color? = nil, tilt: Bool = true) {
        self.text = text
        self.size = size
        self.color = color
        self.tilt = tilt
    }

    public var body: some View {
        let theme = RuckusTheme.current
        Text(text)
            .font(.ruckus(size, weight: .black))
            .multilineTextAlignment(.center)
            .themedTitleFill(color: color, theme: theme)
            .themedTitleEffect(size: size, theme: theme)
            .rotationEffect(.degrees(tilt ? -2 : 0))
    }
}

extension View {
    @ViewBuilder fileprivate func themedTitleFill(color: Color?, theme: RuckusTheme) -> some View {
        if let color {
            foregroundStyle(color)
        } else if theme.style == .stage {
            foregroundStyle(LinearGradient(
                colors: [Color(hex: "#FFF1B8"), theme.highlight, Color(hex: "#E08A00")],
                startPoint: .top,
                endPoint: .bottom
            ))
        } else {
            foregroundStyle(theme.style == .sticker ? .white : theme.ink)
        }
    }

    @ViewBuilder fileprivate func themedTitleEffect(size: CGFloat, theme: RuckusTheme) -> some View {
        let unit = max(1, size / 24)
        switch theme.style {
        case .neon:
            self
                .shadow(color: theme.accent2, radius: 0, x: unit, y: unit)
                .shadow(color: theme.accent.opacity(0.9), radius: unit * 3)
                .shadow(color: theme.accent.opacity(0.6), radius: unit * 8)
        case .sticker:
            self.stickerOutline(theme.outline, width: unit)
                .shadow(color: theme.outline, radius: 0, x: unit * 1.6, y: unit * 1.6)
        case .stage:
            self
                .shadow(color: Color(hex: "#7A3E00"), radius: 0, x: 0, y: unit)
                .shadow(color: theme.highlight.opacity(0.4), radius: unit * 5)
        }
    }

    /// A text outline made of hard shadows (SwiftUI has no text stroke).
    fileprivate func stickerOutline(_ color: Color, width: CGFloat) -> some View {
        self
            .shadow(color: color, radius: 0, x: width, y: 0)
            .shadow(color: color, radius: 0, x: -width, y: 0)
            .shadow(color: color, radius: 0, x: 0, y: width)
            .shadow(color: color, radius: 0, x: 0, y: -width)
    }
}

// MARK: - Surfaces

extension View {
    /// A themed card: the theme's surface, border and shadow. `highlighted` is the focused
    /// or chosen card.
    public func ruckusCard(cornerRadius: CGFloat = 28, highlighted: Bool = false) -> some View {
        modifier(RuckusCardModifier(cornerRadius: cornerRadius, highlighted: highlighted))
    }

    /// A solid colored tile (answer buttons, the buzzer, badges) in the theme's style.
    public func ruckusTile(_ color: Color, cornerRadius: CGFloat = 26, highlighted: Bool = false) -> some View {
        modifier(RuckusTileModifier(color: color, cornerRadius: cornerRadius, highlighted: highlighted))
    }

    /// Pops in with a bounce when it appears, after `delay` seconds.
    public func popIn(delay: Double = 0) -> some View {
        modifier(PopInModifier(delay: delay))
    }

    /// Gently pulses while `active` (a buzzer waiting to be pressed, a timer running out).
    public func pulse(_ active: Bool = true, amount: CGFloat = 0.05, period: Double = 0.9) -> some View {
        modifier(PulseModifier(active: active, amount: amount, period: period))
    }

    /// A quick horizontal shake each time `trigger` changes (wrong answer, locked out).
    public func shake<T: Equatable>(on trigger: T) -> some View {
        modifier(ShakeModifier(trigger: trigger))
    }
}

struct RuckusCardModifier: ViewModifier {
    let cornerRadius: CGFloat
    let highlighted: Bool

    func body(content: Content) -> some View {
        let theme = RuckusTheme.current
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        switch theme.style {
        case .neon:
            content
                .foregroundStyle(theme.cardInk)
                .background(theme.card, in: shape)
                .overlay(shape.strokeBorder(highlighted ? theme.accent : theme.cardStroke, lineWidth: highlighted ? 5 : 3))
                .shadow(color: highlighted ? theme.accent.opacity(0.7) : .clear, radius: 30)
        case .sticker:
            content
                .foregroundStyle(theme.cardInk)
                .background(highlighted ? Color(hex: "#FFF6D6") : theme.card, in: shape)
                .overlay(shape.strokeBorder(theme.outline, lineWidth: 5))
                .shadow(color: theme.outline, radius: 0, x: highlighted ? 12 : 7, y: highlighted ? 12 : 7)
        case .stage:
            content
                .foregroundStyle(theme.cardInk)
                .background(LinearGradient(colors: [theme.card.opacity(1), theme.backgroundTop], startPoint: .top, endPoint: .bottom), in: shape)
                .overlay(shape.strokeBorder(highlighted ? theme.highlight : theme.cardStroke, lineWidth: highlighted ? 5 : 3))
                .shadow(color: .black.opacity(0.45), radius: 16, y: 10)
        }
    }
}

struct RuckusTileModifier: ViewModifier {
    let color: Color
    let cornerRadius: CGFloat
    let highlighted: Bool

    func body(content: Content) -> some View {
        let theme = RuckusTheme.current
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        switch theme.style {
        case .neon:
            content
                .foregroundStyle(.white)
                .background {
                    ZStack(alignment: .bottom) {
                        shape.fill(color.gradient)
                        // A darker lip along the bottom makes the tile look pressable.
                        shape.strokeBorder(.black.opacity(0.18), lineWidth: 6)
                            .mask(alignment: .bottom) { Rectangle().frame(height: 10) }
                    }
                }
                .overlay(shape.strokeBorder(.white, lineWidth: highlighted ? 6 : 0))
                .shadow(color: color.opacity(highlighted ? 0.9 : 0.35), radius: highlighted ? 34 : 14)
        case .sticker:
            content
                .foregroundStyle(.white)
                .background(color, in: shape)
                .overlay(shape.strokeBorder(theme.outline, lineWidth: 5))
                .overlay(shape.inset(by: -9).strokeBorder(theme.highlight, lineWidth: highlighted ? 6 : 0))
                .shadow(color: theme.outline, radius: 0, x: 6, y: 6)
        case .stage:
            content
                .foregroundStyle(.white)
                .background(
                    LinearGradient(
                        colors: [color.blended(with: .white, amount: 0.25), color, color.blended(with: .black, amount: 0.25)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    in: shape
                )
                .overlay(shape.strokeBorder(highlighted ? theme.highlight : .white.opacity(0.35), lineWidth: highlighted ? 6 : 3))
                .shadow(color: highlighted ? theme.highlight.opacity(0.6) : .black.opacity(0.5), radius: highlighted ? 30 : 12, y: 8)
        }
    }
}

extension Color {
    /// Blends toward `other` (`Color.mix` needs iOS/tvOS 18).
    func blended(with other: Color, amount: Double) -> Color {
        #if canImport(UIKit)
        let a = UIColor(self), b = UIColor(other)
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = CGFloat(amount)
        return Color(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, opacity: a1 + (a2 - a1) * t)
        #else
        return self
        #endif
    }
}

struct PopInModifier: ViewModifier {
    let delay: Double
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(shown || reduceMotion ? 1 : 0.4)
            .opacity(shown || reduceMotion ? 1 : 0)
            .onAppear {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.55).delay(delay)) {
                    shown = true
                }
            }
    }
}

struct PulseModifier: ViewModifier {
    let active: Bool
    let amount: CGFloat
    let period: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if active, !reduceMotion {
            TimelineView(.animation) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                content.scaleEffect(1 + amount * 0.5 * (1 + sin(t * 2 * .pi / period)))
            }
        } else {
            content
        }
    }
}

struct ShakeModifier<T: Equatable>: ViewModifier {
    let trigger: T
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .onChange(of: trigger) {
                Task { @MainActor in
                    for x in [14.0, -12, 9, -6, 3, 0] {
                        withAnimation(.easeInOut(duration: 0.05)) { offset = x }
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                }
            }
    }
}

// MARK: - Small pieces

/// A rounded label in the highlight color ("Ready for players", points).
public struct RuckusPill: View {
    let text: String
    var systemImage: String?
    var color: Color?
    var fontSize: CGFloat

    public init(_ text: String, systemImage: String? = nil, color: Color? = nil, fontSize: CGFloat = 28) {
        self.text = text
        self.systemImage = systemImage
        self.color = color
        self.fontSize = fontSize
    }

    public var body: some View {
        let theme = RuckusTheme.current
        let fill = color ?? theme.highlight
        HStack(spacing: fontSize * 0.35) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.ruckus(fontSize, weight: .bold))
        .foregroundStyle(theme.style == .neon && color == nil ? theme.accent2 : theme.inkOnHighlight)
        .padding(.horizontal, fontSize * 0.8)
        .padding(.vertical, fontSize * 0.3)
        .background(
            theme.style == .neon && color == nil ? AnyShapeStyle(theme.accent2.opacity(0.16)) : AnyShapeStyle(fill),
            in: Capsule()
        )
        .overlay {
            if theme.style == .sticker { Capsule().strokeBorder(theme.outline, lineWidth: 3) }
        }
    }
}

/// A player's colored circle with their initial, in the theme's style.
public struct PlayerAvatar: View {
    let player: Player
    var size: CGFloat
    var glowing: Bool

    public init(player: Player, size: CGFloat = 140, glowing: Bool = false) {
        self.player = player
        self.size = size
        self.glowing = glowing
    }

    public var body: some View {
        let theme = RuckusTheme.current
        let color = player.color.color
        Circle()
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay {
                Text(String(player.name.prefix(1)).uppercased())
                    .font(.ruckus(size * 0.48, weight: .black))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.2), radius: 0, x: 0, y: size * 0.02)
            }
            .overlay {
                switch theme.style {
                case .neon: Circle().strokeBorder(.white.opacity(0.25), lineWidth: max(2, size * 0.04))
                case .sticker: Circle().strokeBorder(theme.outline, lineWidth: max(2, size * 0.05))
                case .stage: Circle().strokeBorder(theme.highlight, lineWidth: max(2, size * 0.05))
                }
            }
            .shadow(color: theme.style == .sticker ? theme.outline : .clear, radius: 0, x: size * 0.04, y: size * 0.04)
            .shadow(color: color.opacity(glowing || theme.style == .neon ? 0.7 : 0), radius: glowing ? size * 0.35 : size * 0.15)
            .opacity(player.isConnected ? 1 : 0.35)
            .saturation(player.isConnected ? 1 : 0.2)
    }
}

/// A countdown bar in the theme's colors; turns `danger` in the last quarter.
public struct ThemedTimerBar: View {
    let fraction: Double
    var height: CGFloat

    public init(fraction: Double, height: CGFloat = 18) {
        self.fraction = fraction
        self.height = height
    }

    public var body: some View {
        let theme = RuckusTheme.current
        let clamped = min(max(fraction, 0), 1)
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(theme.track)
                Capsule()
                    .fill(clamped > 0.25 ? theme.accent2 : theme.danger)
                    .frame(width: proxy.size.width * clamped)
                    .shadow(color: (clamped > 0.25 ? theme.accent2 : theme.danger).opacity(theme.style == .neon ? 0.8 : 0), radius: 10)
                    .animation(.linear(duration: 0.1), value: clamped)
            }
        }
        .frame(height: height)
    }
}

/// A countdown ring with the seconds in the middle.
public struct ThemedTimerRing: View {
    let fraction: Double
    let seconds: Int
    var size: CGFloat

    public init(fraction: Double, seconds: Int, size: CGFloat = 76) {
        self.fraction = fraction
        self.seconds = seconds
        self.size = size
    }

    public var body: some View {
        let theme = RuckusTheme.current
        let clamped = min(max(fraction, 0), 1)
        let color = clamped > 0.2 ? theme.accent2 : theme.danger
        ZStack {
            Circle().fill(theme.card)
            Circle().stroke(theme.track, lineWidth: size * 0.11)
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(color, style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.1), value: clamped)
            Text("\(seconds)")
                .font(.ruckus(size * 0.42, weight: .black))
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .foregroundStyle(theme.cardInk)
        }
        .frame(width: size, height: size)
        .pulse(clamped <= 0.2 && clamped > 0, amount: 0.08, period: 0.5)
    }
}
#endif
