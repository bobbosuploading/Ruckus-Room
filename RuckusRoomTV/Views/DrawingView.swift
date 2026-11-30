import RuckusCore
import SwiftUI

/// The TV side of Draw & Guess: intro, the live drawing with the hint and guess feed,
/// the reveal after each turn, final results, and the pause menu.
struct DrawingView: View {
    let director: RoomDirector
    let game: DrawingGame

    var body: some View {
        ZStack {
            switch game.phase {
            case .notStarted, .intro:
                DrawingIntroView(game: game)
                    // Something has to hold focus for the remote's Play/Pause and Menu to arrive.
                    .focusable(!game.isPaused)
                    .disabled(game.isPaused)
            case .choosing, .drawing, .reveal:
                DrawingTurnView(game: game, players: director.session.players)
                    .focusable(!game.isPaused)
                    .disabled(game.isPaused)
            case .finished:
                GameResultsView(director: director, game: game)
            }

            if game.isPaused {
                GamePauseOverlay(director: director, game: game)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.easeInOut(duration: 0.25), value: game.phase)
    }
}

private struct DrawingIntroView: View {
    let game: DrawingGame

    var body: some View {
        VStack(spacing: 40) {
            Text(DrawingGame.info.name)
                .font(.system(size: 110, weight: .black, design: .rounded))
            Text("When it's your turn, pick a secret word and draw it on your phone.\nEveryone else types guesses. Faster guesses score more, and so does a drawing people get.")
                .font(.title2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text([game.settings.subtitle, "\(game.turnCount) turns"].compactMap { $0 }.joined(separator: " · "))
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("\(Int(game.timeLeft.rounded(.up)))")
                .font(.system(size: 160, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .padding(.horizontal, 120)
    }
}

private struct DrawingTurnView: View {
    let game: DrawingGame
    let players: [Player]

    private var drawerPlayer: Player? { players.first { $0.id == game.drawer } }

    var body: some View {
        VStack(spacing: 28) {
            header
            HStack(alignment: .top, spacing: 48) {
                canvas
                VStack(alignment: .leading, spacing: 28) {
                    hintPanel
                    GuessFeed(game: game, players: players)
                        .frame(maxHeight: .infinity, alignment: .top)
                    DrawingScoreList(game: game, players: players)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .padding(.horizontal, 80)
        .padding(.vertical, 50)
    }

    private var header: some View {
        HStack(spacing: 18) {
            if let drawerPlayer {
                PlayerAvatar(player: drawerPlayer, size: 56)
                Text(game.phase == .choosing ? "\(drawerPlayer.name) is picking a word…" : "\(drawerPlayer.name) is drawing")
                    .font(.title2.bold())
            }
            Spacer()
            Text(game.settings.rounds > 1 ? "Round \(game.round) of \(game.settings.rounds)" : "Turn \(game.turnIndex + 1) of \(game.turnCount)")
                .font(.title3)
                .foregroundStyle(.secondary)
            if game.phase != .reveal {
                TimerRing(fraction: game.timeLeft / game.phaseLength, seconds: Int(game.timeLeft.rounded(.up)))
            }
        }
        .frame(height: 70)
    }

    private var canvas: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28).fill(.white)
            Canvas { context, size in
                StrokeRenderer.draw(game.strokes, in: context, size: size)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28))

            if game.phase == .choosing {
                VStack(spacing: 24) {
                    Image(systemName: "pencil.and.scribble")
                        .font(.system(size: 120))
                    Text("Get ready to guess!")
                        .font(.title.bold())
                }
                .foregroundStyle(.black.opacity(0.35))
            }

            if game.phase == .reveal {
                RevealBanner(game: game, players: players)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 780, height: 780)
        .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
    }

    @ViewBuilder private var hintPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch game.phase {
            case .drawing:
                Text(game.hint)
                    .font(.system(size: 58, weight: .heavy, design: .monospaced))
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                Text("\(GuessMatcher.letterCount(game.word?.word ?? "")) letters · type your guess on your phone")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .reveal:
                Text((game.word?.word ?? "").uppercased())
                    .font(.system(size: 58, weight: .heavy, design: .rounded))
                    .foregroundStyle(.green)
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                Text(game.solvedBy.isEmpty ? "Nobody got it this time." : "\(game.solvedBy.count) of \(game.guessers.count) got it")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            default:
                Text("? ? ?")
                    .font(.system(size: 58, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.secondary)
                Text("The word appears as blanks once drawing starts.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(28)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 24))
    }
}

/// A countdown ring with the seconds left in the middle.
private struct TimerRing: View {
    let fraction: Double
    let seconds: Int

    var body: some View {
        ZStack {
            Circle().stroke(.white.opacity(0.15), lineWidth: 8)
            Circle()
                .trim(from: 0, to: min(max(fraction, 0), 1))
                .stroke(fraction > 0.2 ? Color.accentColor : Color.red, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 0.1), value: fraction)
            Text("\(seconds)")
                .font(.title2.bold())
                .monospacedDigit()
        }
        .frame(width: 70, height: 70)
    }
}

/// The latest guesses, newest at the bottom. Right and close guesses hide what was typed.
private struct GuessFeed: View {
    let game: DrawingGame
    let players: [Player]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if game.guesses.isEmpty, game.phase == .drawing {
                Text("Guesses show up here.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
            }
            ForEach(game.guesses.suffix(7)) { guess in
                if let player = players.first(where: { $0.id == guess.player }) {
                    row(guess, player)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }
        .animation(.spring(duration: 0.3), value: game.guesses.count)
    }

    private func row(_ guess: DrawingGame.Guess, _ player: Player) -> some View {
        HStack(spacing: 14) {
            Circle().fill(player.color.color).frame(width: 26, height: 26)
            switch guess.verdict {
            case .correct:
                Text("\(player.name) got it!").bold().foregroundStyle(.green)
                Spacer()
                Text("+\(guess.points)").monospacedDigit().foregroundStyle(.green)
            case .close:
                Text("\(player.name) is close!").bold().foregroundStyle(.yellow)
            case .wrong:
                Text(player.name).foregroundStyle(.secondary)
                Text(guess.text).lineLimit(1)
            }
        }
        .font(.title3)
    }
}

/// Everyone's score, with a check for who guessed this turn and a pencil for the drawer.
private struct DrawingScoreList: View {
    let game: DrawingGame
    let players: [Player]

    var body: some View {
        HStack(spacing: 28) {
            ForEach(players) { player in
                VStack(spacing: 6) {
                    PlayerAvatar(player: player, size: 64)
                        .overlay(alignment: .bottomTrailing) { badge(for: player) }
                    Text(player.name).font(.caption).lineLimit(1)
                    if game.phase == .reveal, let points = game.turnPoints[player.id], points > 0 {
                        Text("+\(points)").font(.callout.bold().monospacedDigit()).foregroundStyle(.green)
                    } else {
                        Text("\(game.scores[player.id] ?? 0)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 110)
            }
        }
    }

    @ViewBuilder private func badge(for player: Player) -> some View {
        if player.id == game.drawer {
            Image(systemName: "pencil.circle.fill").font(.title2).foregroundStyle(.white, .orange)
        } else if game.solvedBy.contains(player.id) {
            Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.white, .green)
        } else if game.waitingFor.contains(player.id) {
            Image(systemName: "wifi.slash").font(.title3).foregroundStyle(.yellow)
        }
    }
}

/// Over the drawing after a turn: the word and who got it.
private struct RevealBanner: View {
    let game: DrawingGame
    let players: [Player]

    var body: some View {
        VStack(spacing: 18) {
            Text("The word was")
                .font(.title3)
                .foregroundStyle(.secondary)
            Text((game.word?.word ?? "").uppercased())
                .font(.system(size: 64, weight: .black, design: .rounded))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
            if !game.solvedBy.isEmpty {
                let names = game.solvedBy.compactMap { id in players.first { $0.id == id }?.name }
                Text("Got it: \(ListFormatter.localizedString(byJoining: names))")
                    .font(.title3)
                    .multilineTextAlignment(.center)
            }
        }
        .foregroundStyle(.white)
        .padding(40)
        .frame(maxWidth: 640)
        .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 28))
    }
}
