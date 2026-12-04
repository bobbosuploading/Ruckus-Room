@preconcurrency import CoreMotion
import RuckusCore
import SwiftUI

/// Renders any `ControllerLayout` the host sends. New layout kinds get added here
/// (and in the future web controller) as milestones need them.
struct ControllerLayoutView: View {
    let layout: ControllerLayout
    let send: (InputValue) -> Void

    var body: some View {
        switch layout.content {
        case .waiting(let waiting):
            VStack(spacing: 18) {
                Image(systemName: "tv.fill")
                    .font(.system(size: 76))
                    .foregroundStyle(theme.accent2)
                    .shadow(color: theme.accent2.opacity(0.7), radius: 18)
                    .pulse(amount: 0.06, period: 1.6)
                Text(waiting.message ?? "Look at the TV")
                    .font(.ruckus(26, weight: .heavy))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(theme.inkSecondary)
            }

        case .buttons(let buttons):
            ButtonsView(buttons: buttons, send: send)

        case .bigButton(let big):
            let color = big.color?.color ?? theme.danger
            if let pressID = big.pressID {
                // Hold to shake the dice on the TV, let go to roll (or shake the phone).
                HoldBigButton(big: big, pressID: pressID, color: color, send: send)
                    .id(layout.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Button {
                    send(.tap)
                } label: {
                    BigButtonFace(big: big, label: big.label, color: color)
                        .pulse(amount: 0.03, period: 1.1)
                }
                .buttonStyle(SquishButtonStyle(pressedScale: 0.88))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .textInput(let input):
            TextInputView(input: input, layoutID: layout.id, send: send)

        case .drawCanvas(let pad):
            DrawPadView(pad: pad, send: send)
                // A new pad (next turn) starts blank; the same pad sent again keeps the drawing.
                .id(layout.id)

        default:
            // tilt (M3), vote / secretCard (M5).
            // New layout kinds should use the Theme helpers (ruckusTile, ThemedChoiceLabel, Font.ruckus).
            ContentUnavailableView(
                "Not supported yet",
                systemImage: "hammer",
                description: Text("This controller doesn't know the \"\(layout.content.kind.rawValue)\" layout yet.")
            )
        }
    }

    private var theme: RuckusTheme { .current }

    /// Small symbols on well-known buttons; anything else gets none.
    static func symbol(for id: String) -> String? {
        switch id {
        case "ready": "hand.thumbsup.fill"
        case "start", "confirmStart", "playAgain", "resume": "play.fill"
        case "endGame": "stop.fill"
        case "buzz": "bolt.fill"
        default: id.hasPrefix("game-") ? "gamecontroller.fill" : nil
        }
    }
}

/// Choice buttons. Stacked tiles by default; with `columns` they sit in a grid in the same
/// spots as on the TV, and the `.pads` style draws Echo's square color pads.
private struct ButtonsView: View {
    let buttons: ControllerLayout.Buttons
    let send: (InputValue) -> Void

    private var theme: RuckusTheme { .current }
    private var columns: Int { max(1, min(buttons.columns ?? 1, 4)) }
    private var isPads: Bool { buttons.style == .pads }

    var body: some View {
        VStack(spacing: 14) {
            if let prompt = buttons.prompt {
                Text(prompt)
                    .font(.ruckus(22, weight: .heavy))
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 4)
            }
            // Options with a `section` sit under its heading (the leader's game list, grouped
            // like the TV's rows). Without sections it's one group with no heading.
            ForEach(groups, id: \.first) { group in
                if let title = buttons.options[group[0]].section {
                    sectionHeading(title)
                }
                options(group)
            }
        }
    }

    /// Runs of option indices that share a section, in order.
    private var groups: [[Int]] {
        var groups: [[Int]] = []
        for (index, option) in buttons.options.enumerated() {
            if let last = groups.last?.last, buttons.options[last].section == option.section {
                groups[groups.count - 1].append(index)
            } else {
                groups.append([index])
            }
        }
        return groups
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.ruckus(15, weight: .black))
            .tracking(1.5)
            .foregroundStyle(theme.inkSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func options(_ indices: [Int]) -> some View {
        if columns == 1 && !isPads {
            ForEach(indices, id: \.self) { index in
                let option = buttons.options[index]
                button(option, index: index) {
                    ThemedChoiceLabel(
                        text: option.label,
                        color: color(option, index),
                        symbol: ControllerLayoutView.symbol(for: option.id),
                        badge: option.badge.map { ChoiceBadge(text: $0, style: option.badgeStyle ?? .letter, color: color(option, index)) }
                    )
                }
            }
        } else {
            let spacing: CGFloat = isPads ? 18 : 12
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: columns), spacing: spacing) {
                ForEach(indices, id: \.self) { index in
                    let option = buttons.options[index]
                    button(option, index: index) {
                        if isPads {
                            pad(color(option, index))
                        } else {
                            gridTile(option, color: color(option, index))
                        }
                    }
                    .accessibilityLabel(option.label)
                }
            }
            // Square pads in a 2-wide grid can get taller than the screen on small phones.
            .frame(maxWidth: isPads ? 420 : .infinity)
        }
    }

    private func color(_ option: ControllerLayout.Option, _ index: Int) -> Color {
        option.color?.color ?? theme.answerColor(index)
    }

    private func button<Label: View>(_ option: ControllerLayout.Option, index: Int, @ViewBuilder label: () -> Label) -> some View {
        Button {
            send(.button(id: option.id))
        } label: {
            label()
        }
        .buttonStyle(SquishButtonStyle())
        // A game that doesn't fit the player count: faded, still tappable.
        .opacity(option.dimmed == true ? 0.45 : 1)
        .popIn(delay: Double(index) * 0.05)
    }

    /// One of Echo's pads: a rounded square, like the TV's.
    private func pad(_ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 28)
            .fill(color.gradient)
            .aspectRatio(1, contentMode: .fit)
            .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(.white.opacity(0.25), lineWidth: 5))
            .shadow(color: color.opacity(0.7), radius: 16)
            .contentShape(RoundedRectangle(cornerRadius: 28))
    }

    /// A tile in a grid: the badge on top, the label under it, so long answers still fit in a
    /// half-width cell.
    private func gridTile(_ option: ControllerLayout.Option, color: Color) -> some View {
        VStack(spacing: 8) {
            if let badge = option.badge {
                ChoiceBadge(text: badge, style: option.badgeStyle ?? .letter, color: color)
            }
            Text(option.label)
                .font(.ruckus(22, weight: .black))
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 120)
        .ruckusTile(color, cornerRadius: 24)
    }
}

/// The mark in a circle on a choice: "A" like the TV's answers, or a numbered game piece.
struct ChoiceBadge: View {
    let text: String
    let style: ControllerLayout.BadgeStyle
    let color: Color

    var body: some View {
        Text(text)
            .font(.ruckus(22, weight: .black))
            .foregroundStyle(.white)
            .minimumScaleFactor(0.5)
            .frame(width: 42, height: 42)
            .background {
                switch style {
                case .letter:
                    Circle().fill(.black.opacity(0.22))
                case .piece:
                    Circle()
                        .fill(color.gradient)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 4))
                        .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 2)
                }
            }
    }
}

/// Pachisi's Roll! button, drawn like the die on the TV: white, rimmed in the side's color.
/// The look of a `bigButton`: a glowing circle, or the TV's die.
private struct BigButtonFace: View {
    let big: ControllerLayout.BigButton
    let label: String
    let color: Color

    var body: some View {
        switch big.shape ?? .circle {
        case .circle:
            Text(label)
                .font(.ruckus(60, weight: .black))
                .minimumScaleFactor(0.5)
                .padding(30)
                .frame(width: 280, height: 280)
                .background(Circle().fill(color.gradient))
                .overlay(Circle().strokeBorder(.white.opacity(0.25), lineWidth: 10))
                .overlay(Circle().strokeBorder(.black.opacity(0.18), lineWidth: 14).mask(alignment: .bottom) {
                    Rectangle().frame(height: 40)
                })
                .foregroundStyle(.white)
                .shadow(color: color.opacity(0.8), radius: 40)
                .contentShape(Circle())
        case .die:
            // The TV's die: white, with a rim in the side's color.
            DieFace(label: label, color: color)
        }
    }
}

/// A big button you hold (Pachisi's Roll!): finger down sends `pressID` and the TV's die
/// starts tumbling; lifting the finger sends `.tap` and rolls. With `shakeToTap`, shaking the
/// phone does the same: shaking starts the tumble, stopping rolls.
private struct HoldBigButton: View {
    let big: ControllerLayout.BigButton
    let pressID: String
    let color: Color
    let send: (InputValue) -> Void

    @State private var isHeld = false
    /// Already rolled with this layout (a new layout gets a fresh view via `.id`).
    @State private var isDone = false
    @State private var shake = ShakeDetector()

    var body: some View {
        TimelineView(.animation(paused: !isHeld)) { context in
            let wobble = isHeld ? sin(context.date.timeIntervalSinceReferenceDate * 28) * 9 : 0
            BigButtonFace(big: big, label: isHeld ? (big.heldLabel ?? big.label) : big.label, color: color)
                .rotationEffect(.degrees(wobble))
                .scaleEffect(isHeld ? 0.92 : 1)
                .pulse(!isHeld, amount: 0.03, period: 1.1)
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.5), value: isHeld)
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in begin() }
                .onEnded { _ in end() }
        )
        .onAppear {
            guard big.shakeToTap == true else { return }
            shake.start(onStart: { begin() }, onStop: { end() })
        }
        .onDisappear { shake.stop() }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { begin(); end() }
    }

    private func begin() {
        guard !isHeld, !isDone else { return }
        isHeld = true
        send(.button(id: pressID))
        Haptics.play(.medium)
    }

    private func end() {
        guard isHeld, !isDone else { return }
        isHeld = false
        isDone = true
        send(.tap)
        Haptics.play(.heavy)
    }
}

/// Notices the phone being shaken (like shaking dice in your hand), from the accelerometer.
@MainActor
@Observable
final class ShakeDetector {
    /// Acceleration beyond gravity, in g, that counts as a shake.
    static let threshold = 1.3
    /// Shaking stops once there's been no shake for this long.
    static let settleTime: TimeInterval = 0.45

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var isShaking = false
    @ObservationIgnored private var lastShake: TimeInterval = 0

    func start(onStart: @escaping @MainActor () -> Void, onStop: @escaping @MainActor () -> Void) {
        guard motion.isDeviceMotionAvailable, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 50
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            let a = data.userAcceleration
            let magnitude = (a.x * a.x + a.y * a.y + a.z * a.z).squareRoot()
            let now = data.timestamp
            MainActor.assumeIsolated {
                guard let self else { return }
                if magnitude > Self.threshold {
                    self.lastShake = now
                    if !self.isShaking {
                        self.isShaking = true
                        onStart()
                    }
                } else if self.isShaking, now - self.lastShake > Self.settleTime {
                    self.isShaking = false
                    onStop()
                }
            }
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
        isShaking = false
    }
}

private struct DieFace: View {
    let label: String
    let color: Color

    var body: some View {
        let size: CGFloat = 250
        RoundedRectangle(cornerRadius: 50)
            .fill(.white)
            .overlay(RoundedRectangle(cornerRadius: 50).strokeBorder(color, lineWidth: 12))
            .overlay {
                // Faint corner pips behind the label, so it reads as a die at a glance.
                ZStack {
                    ForEach(Array([(-1, -1), (1, -1), (-1, 1), (1, 1)].enumerated()), id: \.offset) { _, spot in
                        Circle()
                            .fill(Color(white: 0.12).opacity(0.14))
                            .frame(width: size * 0.15, height: size * 0.15)
                            .offset(x: CGFloat(spot.0) * size * 0.27, y: CGFloat(spot.1) * size * 0.27)
                    }
                }
            }
            .overlay {
                Text(label)
                    .font(.ruckus(54, weight: .black))
                    .foregroundStyle(color)
                    .minimumScaleFactor(0.5)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .padding(28)
            }
            .frame(width: size, height: size)
            .shadow(color: color.opacity(0.7), radius: 30)
            .contentShape(RoundedRectangle(cornerRadius: 50))
    }
}

/// A text field with a send button (guesses in the drawing game). Stays on screen with the
/// keyboard up between attempts; the field clears when the host sends a new attempt.
/// Optional `choices` (kid mode's word buttons) send their label as if typed; while they're
/// showing, the keyboard stays down so it doesn't cover them. After a wrong tap the host can
/// lock them for a few seconds (`choicesLockedFor`): they grey out under a countdown and come
/// back on by themselves, while typing keeps working.
private struct TextInputView: View {
    let input: ControllerLayout.TextInput
    let layoutID: String
    let send: (InputValue) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool
    /// When the word buttons unlock, counted from when this screen arrived.
    @State private var unlocksAt: Date?

    var body: some View {
        VStack(spacing: 18) {
            Text(input.prompt)
                .font(.ruckus(22, weight: .heavy))
                .multilineTextAlignment(.center)
            if let hint = input.hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 30, weight: .heavy, design: .monospaced))
                    .foregroundStyle(RuckusTheme.current.highlight)
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
            }
            if let feedback = input.feedback {
                Text(feedback)
                    .font(.ruckus(18, weight: .heavy))
                    .foregroundStyle(RuckusTheme.current.warning)
                    .multilineTextAlignment(.center)
                    .popIn()
                    .id(feedback)
            }
            HStack(spacing: 10) {
                TextField(input.placeholder ?? "Type here", text: $text)
                    .font(.ruckus(20, weight: .bold))
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .ruckusCard(cornerRadius: 16, highlighted: isFocused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .focused($isFocused)
                    .onSubmit(submit)
                    .onChange(of: text) { _, newValue in
                        if newValue.count > input.maxLength { text = String(newValue.prefix(input.maxLength)) }
                    }
                Button(action: submit) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 22, weight: .bold))
                        .frame(width: 56, height: 52)
                        .ruckusTile(RuckusTheme.current.accent, cornerRadius: 16)
                }
                .buttonStyle(SquishButtonStyle())
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
                .opacity(text.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
            }
            if let choices = input.choices, !choices.isEmpty {
                TimelineView(.periodic(from: .now, by: unlocksAt == nil ? 60 : 0.25)) { timeline in
                    let left = unlocksAt.map { max(0, Int($0.timeIntervalSince(timeline.date).rounded(.up))) } ?? 0
                    VStack(spacing: 12) {
                        if left > 0 {
                            PickCooldownBanner(seconds: left)
                        }
                        pickGrid(choices, locked: left > 0)
                    }
                }
            }
        }
        .onAppear {
            isFocused = !hasChoices
            startLock()
        }
        .onChange(of: layoutID) {
            text = ""
            isFocused = !hasChoices
        }
        .onChange(of: input) { startLock() }
        .onChange(of: hasChoices) { _, showing in
            if showing { isFocused = false }
        }
    }

    private func startLock() {
        unlocksAt = input.choicesLockedFor.flatMap { $0 > 0 ? Date.now.addingTimeInterval(TimeInterval($0)) : nil }
    }

    private func pickGrid(_ choices: [ControllerLayout.Option], locked: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
            ForEach(Array(choices.enumerated()), id: \.element.id) { index, option in
                Button {
                    guard !locked else { return }
                    send(.text(option.label))
                } label: {
                    Text(option.label)
                        .font(.ruckus(24, weight: .black))
                        .minimumScaleFactor(0.5)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 76)
                        .ruckusTile(option.color?.color ?? RuckusTheme.current.answerColor(index), cornerRadius: 20)
                }
                .buttonStyle(SquishButtonStyle())
                .disabled(locked)
                .opacity(locked ? 0.35 : 1)
                .saturation(locked ? 0.2 : 1)
                .animation(.easeOut(duration: 0.25), value: locked)
                .popIn(delay: Double(index) * 0.05)
            }
        }
    }

    private var hasChoices: Bool { !(input.choices ?? []).isEmpty }

    private func submit() {
        let guess = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !guess.isEmpty else { return }
        send(.text(guess))
        text = ""
        isFocused = !hasChoices // keep the keyboard up for the next guess
    }
}

/// Shown over kid mode's word buttons while they're locked after a wrong tap.
private struct PickCooldownBanner: View {
    let seconds: Int

    var body: some View {
        HStack(spacing: 12) {
            Text("\(seconds)")
                .font(.ruckus(34, weight: .black))
                .monospacedDigit()
                .frame(width: 56, height: 56)
                .background(Circle().fill(RuckusTheme.current.highlight.opacity(0.25)))
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: seconds)
            VStack(alignment: .leading, spacing: 2) {
                Text("Look at the drawing!")
                    .font(.ruckus(20, weight: .heavy))
                Text("Tap again soon, or type it.")
                    .font(.ruckus(16, weight: .bold))
                    .opacity(0.8)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .ruckusCard(cornerRadius: 18, highlighted: true)
        .popIn()
    }
}

/// A square drawing pad. Draws locally right away and streams the points to the TV in small
/// batches (about every 30 ms), normalized so the TV's canvas size doesn't matter.
private struct DrawPadView: View {
    let pad: ControllerLayout.DrawCanvas
    let send: (InputValue) -> Void

    /// Pen widths as a fraction of the pad's width.
    private static let widths: [Double] = [0.007, 0.015, 0.032]
    private static let batchInterval: TimeInterval = 0.03

    @State private var strokes: [Stroke] = []
    @State private var current: Stroke?
    /// Points of `current` not yet sent.
    @State private var unsent: [StrokePoint] = []
    @State private var lastSent = Date.distantPast
    @State private var nextID = 1
    @State private var color: String?
    @State private var widthIndex = 1

    private var penColor: String { color ?? pad.palette.first ?? "#000000" }

    var body: some View {
        VStack(spacing: 14) {
            if let prompt = pad.prompt {
                Text(prompt)
                    .font(.ruckus(24, weight: .black))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
            }

            GeometryReader { proxy in
                let size = proxy.size
                Canvas { context, canvasSize in
                    StrokeRenderer.draw(strokes, in: context, size: canvasSize)
                    if let current {
                        StrokeRenderer.draw(current, in: context, size: canvasSize)
                    }
                }
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(RuckusTheme.current.accent2.opacity(0.7), lineWidth: 3))
                .shadow(color: RuckusTheme.current.accent2.opacity(0.4), radius: 14)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in moved(to: value.location, in: size) }
                        .onEnded { value in ended(at: value.location, in: size) }
                )
            }
            .aspectRatio(1, contentMode: .fit)

            palette

            if let actions = pad.actions, !actions.isEmpty {
                HStack(spacing: 12) {
                    ForEach(actions) { action in
                        Button {
                            tapped(action.id)
                        } label: {
                            Text(action.label)
                                .font(.ruckus(18, weight: .heavy))
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .ruckusTile(action.color?.color ?? RuckusTheme.current.cardStroke, cornerRadius: 16)
                        }
                        .buttonStyle(SquishButtonStyle())
                    }
                }
            }
        }
        .onAppear {
            // Back from a pause or a rejoin: show what's already on the TV.
            if let saved = pad.strokes, strokes.isEmpty {
                strokes = saved
                nextID = (saved.map(\.id).max() ?? 0) + 1
            }
        }
    }

    /// Colors on one row and pen sizes on the next. The swatches shrink to fit the screen:
    /// on one fixed-size row (9 colors + 3 sizes) the row was wider than an iPhone, so the
    /// first swatch (black) hung off the left edge and couldn't be tapped again.
    private var palette: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(pad.palette, id: \.self) { hex in
                    let selected = hex.caseInsensitiveCompare(penColor) == .orderedSame
                    Button {
                        color = hex
                    } label: {
                        Circle()
                            .fill(Color(hex: hex))
                            .overlay(Circle().stroke(.secondary.opacity(0.5), lineWidth: 1))
                            .overlay(Circle().stroke(RuckusTheme.current.accent, lineWidth: selected ? 3 : 0).padding(-4))
                            .padding(4)
                            .aspectRatio(1, contentMode: .fit)
                            .frame(maxWidth: 40)
                            .scaleEffect(selected ? 1.12 : 1)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Self.colorName(hex))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity)
            .animation(.spring(response: 0.25, dampingFraction: 0.5), value: penColor)

            HStack(spacing: 18) {
                ForEach(Self.widths.indices, id: \.self) { index in
                    Button {
                        widthIndex = index
                    } label: {
                        Circle()
                            .fill(Color(hex: penColor))
                            .overlay(Circle().stroke(.secondary.opacity(0.5), lineWidth: 1))
                            .frame(width: 8 + CGFloat(index) * 8, height: 8 + CGFloat(index) * 8)
                            .frame(width: 40, height: 34)
                            .background(Capsule().fill(.quaternary).opacity(index == widthIndex ? 1 : 0))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(["Thin pen", "Medium pen", "Thick pen"][index])
                    .accessibilityAddTraits(index == widthIndex ? .isSelected : [])
                }
            }
        }
    }

    private static func colorName(_ hex: String) -> String {
        let names = [
            "#1C1C1E": "Black", "#000000": "Black", "#FF3B30": "Red", "#FF9500": "Orange",
            "#FFCC00": "Yellow", "#34C759": "Green", "#007AFF": "Blue", "#AF52DE": "Purple",
            "#8E5A2B": "Brown", "#FFFFFF": "White",
        ]
        return names[hex.uppercased()] ?? "Color"
    }

    private func normalized(_ location: CGPoint, in size: CGSize) -> StrokePoint {
        StrokePoint(
            x: min(max(location.x / max(size.width, 1), 0), 1),
            y: min(max(location.y / max(size.height, 1), 0), 1)
        )
    }

    private func moved(to location: CGPoint, in size: CGSize) {
        let point = normalized(location, in: size)
        if current == nil {
            current = Stroke(id: nextID, color: penColor, width: Self.widths[widthIndex], points: [point], isEnd: false)
            nextID += 1
            unsent = [point]
        } else if let last = current?.points.last, hypot(point.x - last.x, point.y - last.y) >= 0.003 {
            current?.points.append(point)
            unsent.append(point)
        }
        if Date().timeIntervalSince(lastSent) >= Self.batchInterval {
            flush(isEnd: false)
        }
    }

    private func ended(at location: CGPoint, in size: CGSize) {
        guard var stroke = current else { return }
        let point = normalized(location, in: size)
        if stroke.points.last != point {
            stroke.points.append(point)
            unsent.append(point)
        }
        stroke.isEnd = true
        current = stroke
        flush(isEnd: true)
        strokes.append(stroke)
        current = nil
    }

    private func flush(isEnd: Bool) {
        guard let stroke = current, !unsent.isEmpty || isEnd else { return }
        send(.strokes([Stroke(id: stroke.id, color: stroke.color, width: stroke.width, points: unsent, isEnd: isEnd)]))
        unsent = []
        lastSent = Date()
    }

    private func tapped(_ id: String) {
        guard current == nil else { return }
        switch id {
        case "undo": _ = strokes.popLast()
        case "clear": strokes = []
        default: break
        }
        send(.button(id: id))
    }
}

// MARK: - Theme pieces for the phone

// Phone-only pieces of the shared theme. Colors, tiles and confetti live in RuckusCore.

/// Squishes down when pressed and springs back: makes every tap feel physical.
struct SquishButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.5), value: configuration.isPressed)
    }
}

/// A big colored answer/choice button in the theme's tile style.
struct ThemedChoiceLabel: View {
    let text: String
    let color: Color
    var symbol: String?
    var badge: ChoiceBadge?

    var body: some View {
        HStack(spacing: 14) {
            if let badge {
                badge
            } else if let symbol {
                Image(systemName: symbol).font(.system(size: 22, weight: .black))
            }
            Text(text)
                .font(.ruckus(26, weight: .black))
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, minHeight: 72)
        .ruckusTile(color, cornerRadius: 24)
    }
}
