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
        .overlay {
            ConfettiBurst(trigger: celebrations, count: 60, duration: 2.4).ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.25), value: game.phase)
        // A little confetti each time someone guesses the word.
        .onChange(of: game.solvedBy.count) { old, new in
            if new > old { celebrations += 1 }
        }
    }

    @State private var celebrations = 0
}

private struct DrawingIntroView: View {
    let game: DrawingGame

    var body: some View {
        VStack(spacing: 40) {
            RuckusTitle(DrawingGame.info.name, size: 130)
                .popIn()
            Text("When it's your turn, pick a secret word and draw it on your phone.\nEveryone else types guesses. Faster guesses score more, and so does a drawing people get.")
                .font(.ruckus(36, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(RuckusTheme.current.inkSecondary)
            RuckusPill([game.settings.subtitle, "\(game.turnCount) turns"].compactMap { $0 }.joined(separator: " · "))
            CountdownNumber(seconds: Int(game.timeLeft.rounded(.up)))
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
                PlayerAvatar(player: drawerPlayer, size: 60, glowing: true)
                Text(game.phase == .choosing ? "\(drawerPlayer.name) is picking a word…" : "\(drawerPlayer.name) is drawing")
                    .font(.ruckus(40, weight: .black))
            }
            Spacer()
            Text(game.settings.rounds > 1 ? "Round \(game.round) of \(game.settings.rounds)" : "Turn \(game.turnIndex + 1) of \(game.turnCount)")
                .font(.ruckus(28, weight: .bold))
                .foregroundStyle(RuckusTheme.current.inkSecondary)
            if game.phase != .reveal {
                ThemedTimerRing(fraction: game.timeLeft / game.phaseLength, seconds: Int(game.timeLeft.rounded(.up)))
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
        .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(RuckusTheme.current.accent2.opacity(0.7), lineWidth: 5))
        .shadow(color: RuckusTheme.current.accent2.opacity(0.45), radius: 30)
    }

    /// "Topic: Food" when topics are mixed, like trivia's category.
    @ViewBuilder private var topicLabel: some View {
        if let topic = game.wordTopic {
            Label("Topic: \(topic)", systemImage: "tag.fill")
                .font(.ruckus(28, weight: .heavy))
                .foregroundStyle(RuckusTheme.current.accent2)
        }
    }

    @ViewBuilder private var hintPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch game.phase {
            case .drawing:
                topicLabel
                Text(game.hint)
                    .font(.system(size: 58, weight: .heavy, design: .monospaced))
                    .foregroundStyle(RuckusTheme.current.highlight)
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                Text("\(GuessMatcher.letterCount(game.word?.word ?? "")) letters · type your guess on your phone")
                    .font(.ruckus(24, weight: .semibold))
                    .foregroundStyle(RuckusTheme.current.cardInkSecondary)
            case .reveal:
                topicLabel
                Text((game.word?.word ?? "").uppercased())
                    .font(.ruckus(58, weight: .black))
                    .foregroundStyle(RuckusTheme.current.success)
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                    .popIn()
                Text(game.solvedBy.isEmpty ? "Nobody got it this time." : "\(game.solvedBy.count) of \(game.guessers.count) got it")
                    .font(.ruckus(24, weight: .semibold))
                    .foregroundStyle(RuckusTheme.current.cardInkSecondary)
            default:
                Text("? ? ?")
                    .font(.system(size: 58, weight: .heavy, design: .monospaced))
                    .foregroundStyle(RuckusTheme.current.cardInkSecondary)
                Text("The word appears as blanks once drawing starts.")
                    .font(.ruckus(24, weight: .semibold))
                    .foregroundStyle(RuckusTheme.current.cardInkSecondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(28)
        .ruckusCard(cornerRadius: 26)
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
                    .font(.ruckus(30, weight: .semibold))
                    .foregroundStyle(RuckusTheme.current.inkSecondary)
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
        let theme = RuckusTheme.current
        return HStack(spacing: 14) {
            PlayerAvatar(player: player, size: 36)
            switch guess.verdict {
            case .correct:
                Text("\(player.name) got it!").fontWeight(.black).foregroundStyle(theme.success)
                Spacer()
                Text("+\(guess.points)").monospacedDigit().fontWeight(.black).foregroundStyle(theme.success)
            case .close:
                Text("\(player.name) is close!").fontWeight(.heavy).foregroundStyle(theme.highlight)
            case .wrong:
                Text(player.name).foregroundStyle(theme.inkSecondary)
                Text(guess.text).lineLimit(1)
            }
        }
        .font(.ruckus(32, weight: .bold))
        .padding(.vertical, 4)
        .padding(.horizontal, guess.verdict == .correct ? 14 : 0)
        .background {
            if guess.verdict == .correct {
                Capsule().fill(theme.success.opacity(0.18))
            }
        }
    }
}

/// Everyone's score, with a check for who guessed this turn and a pencil for the drawer.
private struct DrawingScoreList: View {
    let game: DrawingGame
    let players: [Player]

    var body: some View {
        // Wraps onto more rows in the side panel, so a big room still fits beside the drawing.
        let compact = players.count > 8
        LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 96 : 110, maximum: 130), spacing: 16)], alignment: .leading, spacing: 14) {
            ForEach(players) { player in
                VStack(spacing: 6) {
                    PlayerAvatar(player: player, size: compact ? 54 : 64, glowing: game.solvedBy.contains(player.id))
                        .overlay(alignment: .bottomTrailing) { badge(for: player) }
                    Text(player.name).font(.ruckus(22, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    if game.phase == .reveal, let points = game.turnPoints[player.id], points > 0 {
                        Text("+\(points)").font(.ruckus(24, weight: .black).monospacedDigit()).foregroundStyle(RuckusTheme.current.success)
                            .popIn()
                    } else {
                        Text("\(game.scores[player.id] ?? 0)").font(.ruckus(24, weight: .bold).monospacedDigit()).foregroundStyle(RuckusTheme.current.inkSecondary)
                    }
                }
                .frame(width: compact ? 96 : 110)
            }
        }
    }

    @ViewBuilder private func badge(for player: Player) -> some View {
        if player.id == game.drawer {
            Image(systemName: "pencil.circle.fill").font(.system(size: 30)).foregroundStyle(.white, RuckusTheme.current.accent)
        } else if game.solvedBy.contains(player.id) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 30)).foregroundStyle(.white, RuckusTheme.current.success)
                .transition(.scale(scale: 0.2).combined(with: .opacity))
        } else if game.waitingFor.contains(player.id) {
            Image(systemName: "wifi.slash").font(.system(size: 24)).foregroundStyle(RuckusTheme.current.highlight)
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
                .font(.ruckus(28, weight: .bold))
                .foregroundStyle(RuckusTheme.current.cardInkSecondary)
            RuckusTitle((game.word?.word ?? "").uppercased(), size: 66)
                .minimumScaleFactor(0.5)
            if !game.solvedBy.isEmpty {
                let names = game.solvedBy.compactMap { id in players.first { $0.id == id }?.name }
                Text("Got it: \(ListFormatter.localizedString(byJoining: names))")
                    .font(.ruckus(28, weight: .bold))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(40)
        .frame(maxWidth: 640)
        .ruckusCard(cornerRadius: 30, highlighted: true)
    }
}
