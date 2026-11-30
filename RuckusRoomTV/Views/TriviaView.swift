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
        .animation(.easeInOut(duration: 0.25), value: game.phase)
    }
}

private struct IntroView: View {
    let game: TriviaGame

    var body: some View {
        VStack(spacing: 40) {
            Text(game.settings.mode == .buzzIn ? TriviaGame.buzzInfo.name : TriviaGame.info.name)
                .font(.system(size: 110, weight: .black, design: .rounded))
            Text(game.settings.mode == .buzzIn
                 ? "Buzz in first, then pick the answer on your phone.\nWrong answers cost \(game.settings.wrongBuzzPenalty) points."
                 : "Answer on your phone. Faster right answers score more.")
                .font(.title2)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Text([game.settings.subtitle, "\(game.questions.count) questions"].compactMap { $0 }.joined(separator: " · "))
                .font(.title3)
                .foregroundStyle(.secondary)
            Text("\(Int(game.phaseTimeLeft.rounded(.up)))")
                .font(.system(size: 160, weight: .heavy, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
    }
}

private struct QuestionView: View {
    let game: TriviaGame
    let players: [Player]

    var body: some View {
        if let question = game.currentQuestion {
            VStack(spacing: 36) {
                HStack {
                    Text("Question \(game.questionIndex + 1) of \(game.questions.count)")
                    if let category = question.category {
                        Text("·")
                        Text(category)
                    }
                    Spacer()
                    if game.phase == .question {
                        Text("\(Int(game.questionTimeLeft.rounded(.up)))")
                            .monospacedDigit()
                            .font(.title.bold())
                    }
                }
                .font(.title3)
                .foregroundStyle(.secondary)

                TimerBar(fraction: game.phase == .question ? game.questionTimeLeft / game.questionTime : 0)

                Text(question.prompt)
                    .font(.system(size: 64, weight: .bold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, minHeight: 200)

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
        if game.phase == .question, game.settings.mode == .buzzIn {
            if let buzzer = game.buzzer, let player = players.first(where: { $0.id == buzzer }) {
                HStack(spacing: 16) {
                    Circle().fill(player.color.color).frame(width: 36, height: 36)
                    Text("\(player.name) buzzed in!")
                    if let left = game.buzzerTimeLeft {
                        Text("\(Int(left.rounded(.up)))").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .font(.title.bold())
            } else {
                Text("Buzz in on your phone!").font(.title2).foregroundStyle(.secondary)
            }
        } else if game.phase == .reveal {
            Text("The answer is \(game.currentQuestion?.correctAnswer ?? "")")
                .font(.title.bold())
                .foregroundStyle(.green)
        }
    }
}

private struct TimerBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.12))
                Capsule()
                    .fill(fraction > 0.25 ? Color.accentColor : Color.red)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
                    .animation(.linear(duration: 0.1), value: fraction)
            }
        }
        .frame(height: 14)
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
                    Text(String(UnicodeScalar(UInt8(65 + index))))
                        .font(.system(size: 40, weight: .black, design: .rounded))
                        .frame(width: 70, height: 70)
                        .background(.black.opacity(0.25), in: Circle())
                    Text(answer)
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 0)
                    if isReveal {
                        if game.settings.mode == .everyone, counts.indices.contains(index), counts[index] > 0 {
                            Text("\(counts[index])")
                                .font(.title2.bold())
                                .padding(.horizontal, 16)
                                .background(.black.opacity(0.25), in: Capsule())
                        }
                        if isCorrect {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 50))
                        }
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 28)
                .frame(height: 120)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 24))
                .opacity(isReveal && !isCorrect ? 0.3 : 1)
                .scaleEffect(isReveal && isCorrect ? 1.04 : 1)
                .animation(.spring(duration: 0.35), value: isReveal)
            }
        }
    }
}

/// Everyone in the room: who has answered, who's locked out, and each score.
private struct PlayerStrip: View {
    let game: TriviaGame
    let players: [Player]

    var body: some View {
        HStack(spacing: 36) {
            ForEach(players) { player in
                VStack(spacing: 8) {
                    PlayerAvatar(player: player, size: 80)
                        .overlay {
                            if game.buzzer == player.id {
                                Circle().stroke(.white, lineWidth: 6).frame(width: 96, height: 96)
                            }
                        }
                        .overlay(alignment: .bottomTrailing) { badge(for: player) }
                    Text(player.name).font(.callout).lineLimit(1)
                    resultLine(for: player)
                }
                .frame(width: 150)
            }
        }
    }

    @ViewBuilder private func badge(for player: Player) -> some View {
        if game.phase == .question {
            if game.lockedIn.contains(player.id) {
                Image(systemName: "checkmark.circle.fill").font(.title).foregroundStyle(.white, .green)
            } else if game.lockedOut.contains(player.id) {
                Image(systemName: "xmark.circle.fill").font(.title).foregroundStyle(.white, .red)
            } else if game.waitingFor.contains(player.id) {
                Image(systemName: "wifi.slash").font(.title3).foregroundStyle(.yellow)
            }
        }
    }

    @ViewBuilder private func resultLine(for player: Player) -> some View {
        let score = game.scores[player.id] ?? 0
        if game.phase == .reveal, let result = game.results[player.id], result.points != 0 || result.choice != nil {
            Text(result.points > 0 ? "+\(result.points)" : (result.points < 0 ? "\(result.points)" : "0"))
                .font(.headline.monospacedDigit())
                .foregroundStyle(result.isCorrect ? .green : .red)
        } else {
            Text("\(score)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}
