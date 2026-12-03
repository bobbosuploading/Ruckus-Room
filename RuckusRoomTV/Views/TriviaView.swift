import RuckusCore
import SwiftUI

/// The TV side of trivia: intro, question with timer, reveal, final results, and the pause menu
/// (the last two are shared with other games, in RoomView.swift).
struct TriviaView: View {
    let director: RoomDirector
    let game: TriviaGame

    var body: some View {
        ZStack {
            switch game.phase {
            case .notStarted, .intro:
                IntroView(game: game)
                    // Something has to hold focus for the remote's Play/Pause and Menu to arrive.
                    // Released while paused so focus can move to the pause menu.
                    .focusable(!game.isPaused)
                    .disabled(game.isPaused)
            case .question, .reveal:
                QuestionView(game: game, players: director.session.players)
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
            ConfettiBurst(trigger: celebrations, count: 90, duration: 2.6).ignoresSafeArea()
        }
        .animation(.easeInOut(duration: 0.25), value: game.phase)
        // Confetti when the answer is revealed and somebody got it.
        .onChange(of: game.phase) { _, phase in
            if phase == .reveal, game.results.values.contains(where: \.isCorrect) {
                celebrations += 1
            }
        }
    }

    @State private var celebrations = 0
}

private struct IntroView: View {
    let game: TriviaGame

    var body: some View {
        let theme = RuckusTheme.current
        VStack(spacing: 40) {
            RuckusTitle(game.settings.mode == .buzzIn ? TriviaGame.buzzInfo.name : TriviaGame.info.name, size: 130)
                .popIn()
            Text(game.settings.mode == .buzzIn
                 ? "Buzz in first, then pick the answer on your phone.\nWrong answers cost \(game.settings.wrongBuzzPenalty) points."
                 : "Answer on your phone. Faster right answers score more.")
                .font(.ruckus(38, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(theme.inkSecondary)
            RuckusPill([game.settings.subtitle, "\(game.questions.count) questions"].compactMap { $0 }.joined(separator: " · "))
            CountdownNumber(seconds: Int(game.phaseTimeLeft.rounded(.up)))
        }
    }
}

private struct QuestionView: View {
    let game: TriviaGame
    let players: [Player]

    var body: some View {
        if let question = game.currentQuestion {
            let theme = RuckusTheme.current
            VStack(spacing: 34) {
                HStack {
                    Text("Question \(game.questionIndex + 1) of \(game.questions.count)")
                    if let category = question.category {
                        Text("·")
                        Text(category)
                    }
                    Spacer()
                    if game.phase == .question {
                        ThemedTimerRing(
                            fraction: game.questionTimeLeft / game.questionTime,
                            seconds: Int(game.questionTimeLeft.rounded(.up))
                        )
                    }
                }
                .font(.ruckus(30, weight: .bold))
                .foregroundStyle(theme.inkSecondary)
                .frame(height: 76)

                ThemedTimerBar(fraction: game.phase == .question ? game.questionTimeLeft / game.questionTime : 0)

                Text(question.prompt)
                    .font(.ruckus(70, weight: .black))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .shadow(color: theme.accent.opacity(0.45), radius: 24)
                    .frame(maxWidth: .infinity, minHeight: 200)
                    .id(game.questionIndex)
                    .transition(.asymmetric(insertion: .scale(scale: 0.7).combined(with: .opacity), removal: .opacity))

                AnswerGrid(game: game, question: question)

                statusBanner
                    .frame(height: 60)

                PlayerStrip(game: game, players: players)
            }
            .padding(.horizontal, 100)
            .padding(.vertical, 60)
        }
    }

    @ViewBuilder private var statusBanner: some View {
        if game.phase == .question, game.isReading {
            Label("Listen…", systemImage: "speaker.wave.2.fill")
                .font(.ruckus(38, weight: .bold))
                .foregroundStyle(RuckusTheme.current.inkSecondary)
                .pulse(amount: 0.04, period: 1.2)
        } else if game.phase == .question, game.settings.mode == .buzzIn {
            if let buzzer = game.buzzer, let player = players.first(where: { $0.id == buzzer }) {
                HStack(spacing: 18) {
                    PlayerAvatar(player: player, size: 54, glowing: true)
                    Text("\(player.name) buzzed in!")
                    if let left = game.buzzerTimeLeft {
                        Text("\(Int(left.rounded(.up)))").monospacedDigit().foregroundStyle(RuckusTheme.current.inkSecondary)
                    }
                }
                .font(.ruckus(46, weight: .black))
                .popIn()
                .id(buzzer)
            } else {
                Text("Buzz in on your phone!")
                    .font(.ruckus(38, weight: .bold))
                    .foregroundStyle(RuckusTheme.current.inkSecondary)
                    .pulse(amount: 0.04, period: 1.2)
            }
        } else if game.phase == .reveal {
            Text("The answer is \(game.currentQuestion?.correctAnswer ?? "")!")
                .font(.ruckus(50, weight: .black))
                .foregroundStyle(RuckusTheme.current.highlight)
                .shadow(color: RuckusTheme.current.highlight.opacity(0.5), radius: 20)
                .popIn()
        }
    }
}

private struct AnswerGrid: View {
    let game: TriviaGame
    let question: PreparedQuestion

    private let columns = [GridItem(.flexible(), spacing: 32), GridItem(.flexible(), spacing: 32)]

    var body: some View {
        let isReveal = game.phase == .reveal
        let counts = game.answerCounts
        LazyVGrid(columns: columns, spacing: 28) {
            ForEach(Array(question.answers.enumerated()), id: \.offset) { index, answer in
                let isCorrect = index == question.correctIndex
                let color = TriviaGame.answerColors[index % TriviaGame.answerColors.count].color
                HStack(spacing: 24) {
                    Text(TriviaGame.answerLetter(index))
                        .font(.ruckus(40, weight: .black))
                        .frame(width: 70, height: 70)
                        .background(.black.opacity(0.22), in: Circle())
                    Text(answer)
                        .font(.ruckus(44, weight: .heavy))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    if isReveal {
                        if game.settings.mode == .everyone, counts.indices.contains(index), counts[index] > 0 {
                            Text("\(counts[index])")
                                .font(.ruckus(34, weight: .black))
                                .padding(.horizontal, 16)
                                .background(.black.opacity(0.25), in: Capsule())
                        }
                        if isCorrect {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 50))
                        }
                    }
                }
                .padding(.horizontal, 28)
                .frame(height: 124)
                .ruckusTile(color, cornerRadius: 28, highlighted: isReveal && isCorrect)
                .opacity(isReveal && !isCorrect ? 0.28 : 1)
                .scaleEffect(isReveal ? (isCorrect ? 1.05 : 0.96) : 1)
                .animation(.spring(response: 0.4, dampingFraction: 0.5), value: isReveal)
                .popIn(delay: Double(index) * 0.07)
            }
        }
    }
}

/// Everyone in the room: who has answered, who's locked out, and each score.
private struct PlayerStrip: View {
    let game: TriviaGame
    let players: [Player]

    /// 9 to 12 players: narrower slots so everyone fits on one row.
    private var compact: Bool { players.count > 8 }

    var body: some View {
        let avatar: CGFloat = compact ? 68 : 80
        HStack(spacing: compact ? 8 : 36) {
            ForEach(players) { player in
                let answered = game.phase == .question && game.lockedIn.contains(player.id)
                VStack(spacing: 8) {
                    PlayerAvatar(player: player, size: avatar, glowing: game.buzzer == player.id)
                        .overlay {
                            if game.buzzer == player.id {
                                Circle().stroke(.white, lineWidth: 6).frame(width: avatar + 16, height: avatar + 16)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) { badge(for: player) }
                        .scaleEffect(answered ? 1.08 : 1)
                        .animation(.spring(response: 0.3, dampingFraction: 0.4), value: answered)
                    Text(player.name).font(.ruckus(compact ? 22 : 26, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    resultLine(for: player)
                }
                .frame(width: compact ? 120 : 150)
            }
        }
    }

    @ViewBuilder private func badge(for player: Player) -> some View {
        if game.phase == .question {
            if game.lockedIn.contains(player.id) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 34)).foregroundStyle(.white, RuckusTheme.current.success)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            } else if game.lockedOut.contains(player.id) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 34)).foregroundStyle(.white, RuckusTheme.current.danger)
            } else if game.waitingFor.contains(player.id) {
                Image(systemName: "wifi.slash").font(.system(size: 26)).foregroundStyle(RuckusTheme.current.highlight)
            }
        }
    }

    @ViewBuilder private func resultLine(for player: Player) -> some View {
        let score = game.scores[player.id] ?? 0
        if game.phase == .reveal, let result = game.results[player.id], result.points != 0 || result.choice != nil {
            Text(result.points > 0 ? "+\(result.points)" : (result.points < 0 ? "\(result.points)" : "0"))
                .font(.ruckus(28, weight: .black).monospacedDigit())
                .foregroundStyle(result.isCorrect ? RuckusTheme.current.success : RuckusTheme.current.danger)
                .popIn()
        } else {
            Text("\(score)")
                .font(.ruckus(28, weight: .bold).monospacedDigit())
                .foregroundStyle(RuckusTheme.current.inkSecondary)
                .contentTransition(.numericText())
        }
    }
}
