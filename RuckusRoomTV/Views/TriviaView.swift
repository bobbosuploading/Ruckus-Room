import RuckusCore
import SwiftUI

/// The TV side of trivia: intro, question with timer, reveal, final results, and the pause menu.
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
                ResultsView(director: director, game: game)
            }

            if game.isPaused {
                PauseOverlay(director: director, game: game)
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

private struct ResultsView: View {
    let director: RoomDirector
    let game: TriviaGame

    var body: some View {
        let standings = game.standings
        VStack(spacing: 40) {
            if let winner = standings.first {
                let tied = standings.filter { $0.place == 1 }
                Text(tied.count > 1 ? "It's a tie!" : "\(winner.player.name) wins!")
                    .font(.system(size: 110, weight: .black, design: .rounded))
                    .foregroundStyle(winner.player.color.color)
            }

            VStack(spacing: 16) {
                ForEach(standings) { standing in
                    HStack(spacing: 28) {
                        Text(Standing.ordinal(standing.place))
                            .font(.title2.bold())
                            .frame(width: 100, alignment: .leading)
                            .foregroundStyle(standing.place == 1 ? .yellow : .secondary)
                        PlayerAvatar(player: standing.player, size: 64)
                        Text(standing.player.name).font(.title2)
                        Spacer()
                        Text("\(standing.score)")
                            .font(.title2.bold().monospacedDigit())
                    }
                    .padding(.horizontal, 32)
                    .padding(.vertical, 12)
                    .background(.white.opacity(standing.place == 1 ? 0.14 : 0.06), in: RoundedRectangle(cornerRadius: 18))
                }
            }
            .frame(width: 1100)

            Text("\(director.leader?.name ?? "The leader") can play again from their phone.")
                .foregroundStyle(.secondary)

            HStack(spacing: 40) {
                Button("Play again") { director.playAgain() }
                Button("Back to games") { director.backToLobby() }
            }
        }
    }
}

private struct PauseOverlay: View {
    let director: RoomDirector
    let game: TriviaGame

    private enum Control: Hashable {
        case skipWaiting, resume, skipQuestion, endGame, ping
    }

    @FocusState private var focus: Control?

    var body: some View {
        ZStack {
            Color.black.opacity(0.7).ignoresSafeArea()
            VStack(spacing: 40) {
                if !game.waitingFor.isEmpty {
                    let names = director.session.players
                        .filter { game.waitingFor.contains($0.id) }
                        .map(\.name)
                    Image(systemName: "wifi.slash").font(.system(size: 80)).foregroundStyle(.yellow)
                    Text("Waiting for \(ListFormatter.localizedString(byJoining: names))…")
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                    Text("Their phone dropped. The game carries on when they're back.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                    Button(names.count == 1 ? "Skip \(names[0])" : "Skip them") { director.skipWaiting() }
                        .focused($focus, equals: .skipWaiting)
                }
                if game.isManuallyPaused {
                    Text("Paused")
                        .font(.system(size: 96, weight: .black, design: .rounded))
                    HStack(spacing: 40) {
                        Button("Resume") { director.togglePause() }
                            .focused($focus, equals: .resume)
                        if game.phase == .question {
                            Button("Skip question") { director.skipQuestion() }
                                .focused($focus, equals: .skipQuestion)
                        }
                        Button("End game") { director.backToLobby() }
                            .focused($focus, equals: .endGame)
                    }
                    if director.debugMode {
                        Button(director.showsPingOverlay ? "Hide ping" : "Show ping") {
                            director.showsPingOverlay.toggle()
                        }
                        .font(.callout)
                        .focused($focus, equals: .ping)
                    }
                }
                Text("Swipe to move, click to choose. \(director.leader?.name ?? "The leader") can also use their phone.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(80)
            .focusSection()
        }
        // Put focus on a button as soon as the menu appears (and when its buttons change),
        // or the remote has nothing to move.
        .onAppear { moveFocusIn() }
        .onChange(of: game.isManuallyPaused) { moveFocusIn() }
        .onChange(of: game.waitingFor) { moveFocusIn() }
    }

    private func moveFocusIn() {
        Task { @MainActor in
            // Let the buttons exist before focusing one.
            try? await Task.sleep(for: .milliseconds(50))
            focus = game.isManuallyPaused ? .resume : (game.waitingFor.isEmpty ? nil : .skipWaiting)
        }
    }
}
