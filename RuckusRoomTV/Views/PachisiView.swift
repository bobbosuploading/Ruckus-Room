import RuckusCore
import SwiftUI

/// The TV side of Pachisi: intro with the teams, the board with every piece, the die and whose
/// turn it is, final results, and the pause menu.
struct PachisiView: View {
    let director: RoomDirector
    let game: PachisiGame

    var body: some View {
        ZStack {
            switch game.phase {
            case .notStarted, .intro:
                PachisiIntroView(game: game, players: director.session.players)
                    // Something has to hold focus for the remote's Play/Pause and Menu to arrive.
                    .focusable(!game.isPaused)
                    .disabled(game.isPaused)
            case .finished:
                GameResultsView(director: director, game: game)
            default:
                HStack(alignment: .center, spacing: 56) {
                    PachisiBoardView(game: game)
                    PachisiTurnPanel(game: game, players: director.session.players)
                        .frame(width: 760)
                }
                .padding(.horizontal, 60)
                .focusable(!game.isPaused)
                .disabled(game.isPaused)
            }

            if game.isPaused {
                GamePauseOverlay(director: director, game: game)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            ConfettiBurst(trigger: celebrations, count: 70, duration: 2.4).ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.25), value: game.phase == .intro)
        // Confetti when a piece makes it home.
        .onChange(of: game.sides.map(\.homeCount)) { old, new in
            if new.reduce(0, +) > old.reduce(0, +) { celebrations += 1 }
        }
    }

    @State private var celebrations = 0
}

// MARK: - Intro

private struct PachisiIntroView: View {
    let game: PachisiGame
    let players: [Player]

    var body: some View {
        let theme = RuckusTheme.current
        VStack(spacing: 36) {
            RuckusTitle(PachisiGame.info.name, size: 130)
                .popIn()
            Text("Tap Roll! on your phone when it's your turn, then pick a piece to move.\nRace them all home to the middle. Land on someone to bump them back to the start!\nA 6 rolls again. Star squares are safe.")
                .font(.ruckus(34, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(theme.inkSecondary)
            if let subtitle = game.settings.subtitle {
                RuckusPill(subtitle)
            }
            HStack(spacing: 36) {
                ForEach(game.sides) { side in
                    SideBadge(side: side, players: players, size: 72)
                        .popIn(delay: 0.1 * Double(side.id))
                }
            }
            CountdownNumber(seconds: Int(game.timeLeft.rounded(.up)))
        }
        .padding(.horizontal, 100)
    }
}

/// A side's color, name, and avatars.
private struct SideBadge: View {
    let side: PachisiGame.Side
    let players: [Player]
    var size: CGFloat = 60
    var highlighted = false

    var body: some View {
        let members = side.members.compactMap { id in players.first { $0.id == id } }
        VStack(spacing: 12) {
            HStack(spacing: -size * 0.25) {
                ForEach(members) { player in
                    PlayerAvatar(player: player, size: size, glowing: highlighted)
                }
            }
            Text(side.name)
                .font(.ruckus(size * 0.42, weight: .heavy))
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .ruckusTile(side.color.color.opacity(0.35), cornerRadius: 24, highlighted: highlighted)
    }
}

// MARK: - Board

private struct PachisiBoardView: View {
    let game: PachisiGame
    var size: CGFloat = 900

    private var cell: CGFloat { size / CGFloat(PachisiBoard.gridSize) }

    /// The side playing on each arm of the board, if any.
    private func side(onArm arm: Int) -> PachisiGame.Side? {
        game.sides.first { $0.boardSide == arm }
    }

    private func armColor(_ arm: Int) -> Color {
        side(onArm: arm)?.color.color ?? RuckusTheme.current.track
    }

    private func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: x * cell, y: y * cell)
    }

    var body: some View {
        let theme = RuckusTheme.current
        ZStack(alignment: .topLeading) {
            // Yards in the corners.
            ForEach(0..<4, id: \.self) { arm in
                let origin = PachisiBoard.yardOrigin(side: arm)
                let color = armColor(arm)
                RoundedRectangle(cornerRadius: cell * 0.6)
                    .fill(color.gradient.opacity(side(onArm: arm) == nil ? 0.25 : 0.85))
                    .overlay {
                        RoundedRectangle(cornerRadius: cell * 0.4)
                            .fill(theme.card.opacity(0.9))
                            .padding(cell * 0.75)
                    }
                    .frame(width: cell * 6 - 8, height: cell * 6 - 8)
                    .position(point(Double(origin.x) + 3, Double(origin.y) + 3))
                // Empty spots pieces wait on.
                if let side = side(onArm: arm) {
                    ForEach(0..<side.pieces.count, id: \.self) { piece in
                        let spot = PachisiBoard.yardSpot(side: arm, piece: piece)
                        Circle()
                            .strokeBorder(color.opacity(0.6), lineWidth: 4)
                            .frame(width: cell * 0.9, height: cell * 0.9)
                            .position(point(spot.x, spot.y))
                    }
                }
            }

            // The loop.
            ForEach(0..<PachisiBoard.trackLength, id: \.self) { index in
                let square = PachisiBoard.track[index]
                let startArm = (0..<4).first { PachisiBoard.startIndex(side: $0) == index }
                let isStar = PachisiBoard.safeIndices.contains(index) && startArm == nil
                RoundedRectangle(cornerRadius: 8)
                    .fill(startArm.map { armColor($0) } ?? theme.backgroundBottom.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.cardStroke, lineWidth: 2))
                    .overlay {
                        if isStar {
                            Image(systemName: "star.fill")
                                .font(.system(size: cell * 0.45))
                                .foregroundStyle(theme.highlight)
                        } else if startArm != nil {
                            Image(systemName: "arrow.right")
                                .font(.system(size: cell * 0.35, weight: .heavy))
                                .foregroundStyle(.white.opacity(0.8))
                                .rotationEffect(.degrees(Double(startArm ?? 0) * 90))
                        }
                    }
                    .frame(width: cell - 4, height: cell - 4)
                    .position(point(Double(square.x) + 0.5, Double(square.y) + 0.5))
            }

            // Home lanes.
            ForEach(0..<4, id: \.self) { arm in
                ForEach(1...PachisiBoard.laneLength, id: \.self) { step in
                    if let square = PachisiBoard.cell(side: arm, progress: PachisiBoard.lastLoopProgress + step) {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(armColor(arm).opacity(side(onArm: arm) == nil ? 0.25 : 0.7))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(theme.cardStroke, lineWidth: 2))
                            .frame(width: cell - 4, height: cell - 4)
                            .position(point(Double(square.x) + 0.5, Double(square.y) + 0.5))
                    }
                }
            }

            // Home in the middle: a triangle per arm.
            ForEach(0..<4, id: \.self) { arm in
                HomeTriangle(arm: arm)
                    .fill(armColor(arm).gradient)
                    .frame(width: cell * 3, height: cell * 3)
                    .position(point(7.5, 7.5))
            }
            Image(systemName: "house.fill")
                .font(.system(size: cell * 0.7))
                .foregroundStyle(.white.opacity(0.85))
                .position(point(7.5, 7.5))

            // Pieces.
            ForEach(pieces, id: \.id) { piece in
                PieceView(
                    color: piece.color,
                    number: piece.piece + 1,
                    size: cell * (piece.stacked ? 0.66 : 0.8),
                    movable: piece.movable,
                    moving: piece.moving
                )
                .position(point(piece.x, piece.y))
                .zIndex(piece.moving ? 2 : (piece.movable ? 1 : 0))
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: piece.x)
                .animation(.spring(response: 0.25, dampingFraction: 0.6), value: piece.y)
            }
        }
        .frame(width: size, height: size, alignment: .topLeading)
        .background {
            RoundedRectangle(cornerRadius: 36)
                .fill(theme.card)
                .overlay(RoundedRectangle(cornerRadius: 36).strokeBorder(theme.cardStroke, lineWidth: 4))
                .padding(-14)
        }
    }

    private struct PlacedPiece {
        var id: String
        var piece: Int
        var color: Color
        var x: Double
        var y: Double
        var stacked: Bool
        var movable: Bool
        var moving: Bool
    }

    /// Every piece with its spot; pieces sharing a square are fanned out so all show.
    private var pieces: [PlacedPiece] {
        var placed: [PlacedPiece] = []
        var bySquare: [String: [Int]] = [:]
        for side in game.sides {
            for (index, progress) in side.pieces.enumerated() {
                let spot = PachisiBoard.position(side: side.boardSide, piece: index, progress: progress)
                let isMine = side.id == game.turnSide
                let moving = game.movingPiece.map { $0.side == side.id && $0.piece == index } ?? false
                placed.append(PlacedPiece(
                    id: "\(side.id)-\(index)",
                    piece: index,
                    color: side.color.color,
                    x: spot.x,
                    y: spot.y,
                    stacked: false,
                    movable: isMine && game.movablePieces.contains(index),
                    moving: moving
                ))
                if let progress, progress < PachisiBoard.home {
                    bySquare["\(spot.x),\(spot.y)", default: []].append(placed.count - 1)
                }
            }
        }
        let fan: [(Double, Double)] = [(-0.2, -0.2), (0.2, 0.2), (0.2, -0.2), (-0.2, 0.2)]
        for indices in bySquare.values where indices.count > 1 {
            for (order, index) in indices.enumerated() {
                let offset = fan[order % fan.count]
                placed[index].x += offset.0
                placed[index].y += offset.1
                placed[index].stacked = true
            }
        }
        return placed
    }
}

/// One arm's quarter of the center square, pointing at the middle.
private struct HomeTriangle: Shape {
    let arm: Int

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY),
        ]
        // Left arm: top-left and bottom-left; top: top-left and top-right; and so on clockwise.
        let pairs = [(0, 3), (0, 1), (1, 2), (3, 2)]
        let pair = pairs[arm % 4]
        var path = Path()
        path.move(to: corners[pair.0])
        path.addLine(to: corners[pair.1])
        path.addLine(to: center)
        path.closeSubpath()
        return path
    }
}

private struct PieceView: View {
    let color: Color
    let number: Int
    let size: CGFloat
    let movable: Bool
    let moving: Bool

    var body: some View {
        Circle()
            .fill(color.gradient)
            .overlay(Circle().strokeBorder(.white, lineWidth: max(3, size * 0.09)))
            .overlay {
                Text("\(number)")
                    .font(.ruckus(size * 0.5, weight: .black))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 0, x: 0, y: 2)
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.35), radius: 4, x: 0, y: 3)
            .shadow(color: movable ? .white : .clear, radius: movable ? 14 : 0)
            .scaleEffect(moving ? 1.25 : 1)
            .pulse(movable, amount: 0.12, period: 0.7)
    }
}

// MARK: - Turn panel

private struct PachisiTurnPanel: View {
    let game: PachisiGame
    let players: [Player]

    private func name(_ id: PlayerID?) -> String {
        players.first { $0.id == id }?.name ?? "The TV"
    }

    var body: some View {
        let theme = RuckusTheme.current
        VStack(spacing: 32) {
            if let side = game.currentSide {
                VStack(spacing: 16) {
                    SideBadge(side: side, players: players, size: 84, highlighted: true)
                    Text(turnLine(side))
                        .font(.ruckus(40, weight: .heavy))
                        .multilineTextAlignment(.center)
                }
                .id("turn-\(side.id)")
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }

            DieView(value: game.die, rollCount: game.rollCount, color: game.currentSide?.color.color ?? theme.accent)
                .frame(height: 220)

            Text(message)
                .font(.ruckus(34, weight: .bold))
                .foregroundStyle(theme.highlight)
                .multilineTextAlignment(.center)
                .frame(minHeight: 90)
                .id(message)
                .transition(.opacity)

            VStack(spacing: 14) {
                ForEach(game.sides) { side in
                    HStack(spacing: 16) {
                        Circle().fill(side.color.color.gradient).frame(width: 34, height: 34)
                        Text(side.name)
                            .font(.ruckus(28, weight: .bold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Spacer()
                        HStack(spacing: 8) {
                            ForEach(0..<side.pieces.count, id: \.self) { piece in
                                Image(systemName: (side.pieces[piece] ?? -1) >= PachisiBoard.home ? "house.fill" : "circle.fill")
                                    .font(.system(size: 22))
                                    .foregroundStyle((side.pieces[piece] ?? -1) >= PachisiBoard.home ? theme.highlight : side.color.color.opacity(0.5))
                            }
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 10)
                    .ruckusCard(cornerRadius: 18, highlighted: side.id == game.turnSide)
                }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: game.turnSide)
    }

    private func turnLine(_ side: PachisiGame.Side) -> String {
        switch game.phase {
        case .rolling:
            return game.roller == nil ? "Rolling for \(side.name)…" : "\(name(game.roller)), tap Roll!"
        case .choosing:
            return "\(name(game.roller)), pick a piece!"
        default:
            return "\(side.name)'s turn"
        }
    }

    private var message: String {
        switch game.lastEvent {
        case .rolled(_, let value):
            return game.phase == .choosing ? "Rolled \(value)! Glowing pieces can move." : "Rolled \(value)!"
        case .noMove(_, let value):
            return "Rolled \(value). No piece can move."
        case .bumped(let by, let bumped):
            let names = bumped.map { game.sides[$0].name }
            return "Bump! \(game.sides[by].name) sent \(names.joined(separator: " and ")) back to the start!"
        case .reachedHome(let side):
            return "\(game.sides[side].name) got a piece home!"
        case .rollAgain:
            return "A 6! Roll again!"
        case nil:
            return ""
        }
    }
}

/// A big die. Tumbles each roll.
private struct DieView: View {
    let value: Int?
    let rollCount: Int
    let color: Color

    var body: some View {
        let size: CGFloat = 200
        RoundedRectangle(cornerRadius: 40)
            .fill(.white)
            .overlay(RoundedRectangle(cornerRadius: 40).strokeBorder(color, lineWidth: 10))
            .overlay { pips(size: size) }
            .frame(width: size, height: size)
            .shadow(color: color.opacity(0.7), radius: 30)
            .opacity(value == nil ? 0.35 : 1)
            .rotationEffect(.degrees(Double(rollCount) * 360))
            .scaleEffect(value == nil ? 0.85 : 1)
            .animation(.spring(response: 0.6, dampingFraction: 0.55), value: rollCount)
    }

    /// Pip spots on a 3 × 3 grid for each face.
    private static let faces: [Int: [(Int, Int)]] = [
        1: [(1, 1)],
        2: [(0, 0), (2, 2)],
        3: [(0, 0), (1, 1), (2, 2)],
        4: [(0, 0), (2, 0), (0, 2), (2, 2)],
        5: [(0, 0), (2, 0), (1, 1), (0, 2), (2, 2)],
        6: [(0, 0), (2, 0), (0, 1), (2, 1), (0, 2), (2, 2)],
    ]

    @ViewBuilder private func pips(size: CGFloat) -> some View {
        if let value, let spots = Self.faces[value] {
            let step = size * 0.27
            ZStack {
                ForEach(Array(spots.enumerated()), id: \.offset) { _, spot in
                    Circle()
                        .fill(Color(white: 0.12))
                        .frame(width: size * 0.17, height: size * 0.17)
                        .offset(x: CGFloat(spot.0 - 1) * step, y: CGFloat(spot.1 - 1) * step)
                }
            }
        } else {
            Image(systemName: "questionmark")
                .font(.system(size: size * 0.4, weight: .heavy))
                .foregroundStyle(color)
        }
    }
}
