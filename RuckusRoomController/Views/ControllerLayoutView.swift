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
            VStack(spacing: 16) {
                Image(systemName: "tv")
                    .font(.system(size: 72))
                Text(waiting.message ?? "Look at the TV")
                    .font(.title2)
                    .multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)

        case .buttons(let buttons):
            VStack(spacing: 16) {
                if let prompt = buttons.prompt {
                    Text(prompt).font(.title3).multilineTextAlignment(.center)
                }
                ForEach(buttons.options) { option in
                    Button {
                        send(.button(id: option.id))
                    } label: {
                        Text(option.label)
                            .font(.title2.bold())
                            .frame(maxWidth: .infinity, minHeight: 72)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(option.color?.color ?? .accentColor)
                }
            }

        case .bigButton(let big):
            Button {
                send(.tap)
            } label: {
                Text(big.label)
                    .font(.system(size: 48, weight: .black))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(big.color?.color ?? .red)

        case .textInput(let input):
            TextInputView(input: input, layoutID: layout.id, send: send)

        case .drawCanvas(let pad):
            DrawPadView(pad: pad, send: send)
                // A new pad (next turn) starts blank; the same pad sent again keeps the drawing.
                .id(layout.id)

        default:
            // tilt (M3), vote / secretCard (M5).
            ContentUnavailableView(
                "Not supported yet",
                systemImage: "hammer",
                description: Text("This controller doesn't know the \"\(layout.content.kind.rawValue)\" layout yet.")
            )
        }
    }
}

/// A text field with a send button (guesses in the drawing game). Stays on screen with the
/// keyboard up between attempts; the field clears when the host sends a new attempt.
private struct TextInputView: View {
    let input: ControllerLayout.TextInput
    let layoutID: String
    let send: (InputValue) -> Void

    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 18) {
            Text(input.prompt)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
            if let hint = input.hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 30, weight: .heavy, design: .monospaced))
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
            }
            if let feedback = input.feedback {
                Text(feedback)
                    .font(.headline)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 10) {
                TextField(input.placeholder ?? "Type here", text: $text)
                    .textFieldStyle(.roundedBorder)
                    .font(.title3)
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
                        .font(.title3)
                        .frame(width: 44, height: 36)
                }
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onAppear { isFocused = true }
        .onChange(of: layoutID) {
            text = ""
            isFocused = true
        }
    }

    private func submit() {
        let guess = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !guess.isEmpty else { return }
        send(.text(guess))
        text = ""
        isFocused = true // keep the keyboard up for the next guess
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
                    .font(.title2.bold())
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
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(.secondary.opacity(0.4)))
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
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(action.color?.color ?? .accentColor)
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

    private var palette: some View {
        HStack(spacing: 8) {
            ForEach(pad.palette, id: \.self) { hex in
                Circle()
                    .fill(Color(hex: hex))
                    .frame(width: 30, height: 30)
                    .overlay(Circle().stroke(.secondary.opacity(0.5), lineWidth: 1))
                    .overlay(Circle().stroke(Color.accentColor, lineWidth: hex == penColor ? 3 : 0).padding(-4))
                    .onTapGesture { color = hex }
            }
            Divider().frame(height: 30)
            ForEach(Self.widths.indices, id: \.self) { index in
                Circle()
                    .fill(Color(hex: penColor))
                    .frame(width: 8 + CGFloat(index) * 8, height: 8 + CGFloat(index) * 8)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(.quaternary).opacity(index == widthIndex ? 1 : 0))
                    .onTapGesture { widthIndex = index }
            }
        }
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
