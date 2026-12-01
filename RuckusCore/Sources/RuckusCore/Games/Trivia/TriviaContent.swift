import Foundation

/// A trivia pack as stored in `Content/trivia/*.json`. See `Content/README.md`.
public struct TriviaPack: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    /// What players pick on the setup screen, e.g. "History". Packs sharing a topic are
    /// pooled. Defaults to the title.
    public var topic: String?
    /// False keeps the pack out of "Mix of everything" (e.g. the Kids packs); it's only
    /// played when its topic is picked. Missing means true.
    public var inMix: Bool?
    public var questions: [TriviaQuestion]

    public init(id: String, title: String, topic: String? = nil, inMix: Bool? = nil, questions: [TriviaQuestion]) {
        self.id = id
        self.title = title
        self.topic = topic
        self.inMix = inMix
        self.questions = questions
    }

    public var topicName: String { topic ?? title }

    /// Whether this pack is played for `topic` (nil: "Mix of everything").
    public func isPlayed(for topic: String?) -> Bool {
        topic == nil ? inMix != false : topicName == topic
    }

    /// Every topic across packs, in a stable order.
    public static func topics(in packs: [TriviaPack]) -> [String] {
        var seen: Set<String> = []
        return packs.map(\.topicName).filter { seen.insert($0).inserted }.sorted()
    }

    /// Problems that would break a game: bad answer counts, out-of-range `correct`, duplicate ids.
    public var problems: [String] {
        var problems: [String] = []
        if questions.isEmpty { problems.append("\(id): no questions") }
        var seen: Set<String> = []
        for question in questions {
            if !seen.insert(question.id).inserted {
                problems.append("\(id)/\(question.id): duplicate id")
            }
            if !(2...6).contains(question.answers.count) {
                problems.append("\(id)/\(question.id): needs 2–6 answers, has \(question.answers.count)")
            }
            if !question.answers.indices.contains(question.correct) {
                problems.append("\(id)/\(question.id): correct index \(question.correct) is out of range")
            }
            if Set(question.answers).count != question.answers.count {
                problems.append("\(id)/\(question.id): repeated answer")
            }
            if let difficulty = question.difficulty, !(1...3).contains(difficulty) {
                problems.append("\(id)/\(question.id): difficulty must be 1, 2 or 3")
            }
            if question.prompt.trimmingCharacters(in: .whitespaces).isEmpty {
                problems.append("\(id)/\(question.id): empty prompt")
            }
        }
        return problems
    }

    /// Loads every `*.json` in `directory`, skipping (and logging) files that don't decode
    /// or have problems.
    public static func loadAll(from directory: URL) -> [TriviaPack] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                do {
                    let pack = try JSONDecoder().decode(TriviaPack.self, from: Data(contentsOf: url))
                    let problems = pack.problems
                    guard problems.isEmpty else {
                        print("[Trivia] Skipping \(url.lastPathComponent): \(problems.joined(separator: "; "))")
                        return nil
                    }
                    return pack
                } catch {
                    print("[Trivia] Couldn't read \(url.lastPathComponent): \(error)")
                    return nil
                }
            }
    }
}

public struct TriviaQuestion: Codable, Sendable, Equatable {
    public var id: String
    public var prompt: String
    public var answers: [String]
    /// Index into `answers`.
    public var correct: Int
    public var category: String?
    /// 1 easy, 2 medium, 3 hard. Missing means easy.
    public var difficulty: Int?

    public init(id: String, prompt: String, answers: [String], correct: Int, category: String? = nil, difficulty: Int? = nil) {
        self.id = id
        self.prompt = prompt
        self.answers = answers
        self.correct = correct
        self.category = category
        self.difficulty = difficulty
    }

    public var level: Int { difficulty ?? 1 }
}

/// The difficulty players choose on the setup screen.
public enum TriviaDifficulty: Int, Sendable, CaseIterable {
    case mixed = 0, easy = 1, medium = 2, hard = 3

    public var name: String {
        switch self {
        case .mixed: "Mixed"
        case .easy: "Easy"
        case .medium: "Medium"
        case .hard: "Hard"
        }
    }
}

/// A question picked for one game, with its answers already shuffled.
public struct PreparedQuestion: Sendable, Equatable {
    /// "packID/questionID", unique across packs.
    public var key: String
    public var prompt: String
    public var category: String?
    public var answers: [String]
    public var correctIndex: Int

    public var correctAnswer: String { answers[correctIndex] }

    /// Picks `count` questions from the packs (all topics if `topic` is nil), and shuffles each
    /// question's answers. Prefers, in order: questions not in `recentlyUsed` (so "Play again"
    /// doesn't repeat), then the chosen difficulty, then the nearest one, so a small pack
    /// still fills a game.
    public static func pick(
        from packs: [TriviaPack],
        count: Int,
        topic: String? = nil,
        difficulty: TriviaDifficulty = .mixed,
        avoiding recentlyUsed: Set<String> = [],
        using rng: inout SeededGenerator
    ) -> [PreparedQuestion] {
        let chosen = packs.filter { $0.isPlayed(for: topic) }
        // A question without its own category shows its pack's topic on the TV.
        let all = chosen.flatMap { pack in
            pack.questions.map { question in
                var question = question
                question.category = question.category ?? pack.topicName
                return (key: "\(pack.id)/\(question.id)", question: question)
            }
        }
        func rank(_ entry: (key: String, question: TriviaQuestion)) -> Int {
            let used = recentlyUsed.contains(entry.key) ? 10 : 0
            let distance = difficulty == .mixed ? 0 : abs(entry.question.level - difficulty.rawValue)
            return used + distance
        }
        // Shuffle first, then a stable sort by rank keeps the order random within each rank.
        let ordered = all.shuffled(using: &rng)
            .enumerated()
            .sorted { a, b in
                let ra = rank(a.element), rb = rank(b.element)
                return ra != rb ? ra < rb : a.offset < b.offset
            }
            .map(\.element)
        return ordered.prefix(count).map { entry in
            let order = Array(entry.question.answers.indices).shuffled(using: &rng)
            return PreparedQuestion(
                key: entry.key,
                prompt: entry.question.prompt,
                category: entry.question.category,
                answers: order.map { entry.question.answers[$0] },
                correctIndex: order.firstIndex(of: entry.question.correct) ?? 0
            )
        }
    }
}
