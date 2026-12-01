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
    /// Who it's for: "kids", "family" (missing means family) or "afterDark". After Dark packs
    /// are only played when the TV's crowd is After Dark; the Kids crowd plays kids packs only.
    /// In kids packs, difficulty means age: 1 is 4–6, 2 is 7–9, 3 is 10–12.
    public var rating: Crowd?
    public var questions: [TriviaQuestion]

    public init(id: String, title: String, topic: String? = nil, inMix: Bool? = nil, rating: Crowd? = nil, questions: [TriviaQuestion]) {
        self.id = id
        self.title = title
        self.topic = topic
        self.inMix = inMix
        self.rating = rating
        self.questions = questions
    }

    public var topicName: String { topic ?? title }

    /// Whether this pack is played for `topic` (nil: "Mix of everything") with `crowd`.
    /// The Kids crowd's mix is every kids pack; the others' mix skips `inMix: false` packs.
    public func isPlayed(for topic: String?, crowd: Crowd = .family) -> Bool {
        guard crowd.allows(rating) else { return false }
        if topic == nil { return crowd == .kids || inMix != false }
        return topicName == topic
    }

    /// Every topic across packs played for `crowd`, in a stable order.
    public static func topics(in packs: [TriviaPack], crowd: Crowd = .family) -> [String] {
        var seen: Set<String> = []
        return packs
            .filter { crowd.allows($0.rating) }
            .map(\.topicName)
            .filter { seen.insert($0).inserted }
            .sorted()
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
    /// The question's difficulty (1–3). In a kids pack, its age band.
    public var level: Int = 1

    public var correctAnswer: String { answers[correctIndex] }

    /// Picks `count` questions from the packs (all topics if `topic` is nil), and shuffles each
    /// question's answers. Prefers, in order: questions not in `recentlyUsed` (so "Play again"
    /// doesn't repeat), then the chosen difficulty, then the nearest one, so a small pack
    /// still fills a game.
    public static func pick(
        from packs: [TriviaPack],
        count: Int,
        topic: String? = nil,
        crowd: Crowd = .family,
        difficulty: TriviaDifficulty = .mixed,
        avoiding recentlyUsed: Set<String> = [],
        using rng: inout SeededGenerator
    ) -> [PreparedQuestion] {
        let chosen = packs.filter { $0.isPlayed(for: topic, crowd: crowd) }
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
                correctIndex: order.firstIndex(of: entry.question.correct) ?? 0,
                level: entry.question.level
            )
        }
    }

    /// Kids crowd: questions take turns between `levels`, one per age band in the room (e.g.
    /// [1, 3] for a 5-year-old and a grown-up), each pitched at its level and labeled on the
    /// TV with its age ("Ages 4–6 · Animals"). A level that runs short fills from the nearest.
    public static func pickTakingTurns(
        levels: [Int],
        from packs: [TriviaPack],
        count: Int,
        topic: String? = nil,
        crowd: Crowd = .kids,
        avoiding recentlyUsed: Set<String> = [],
        using rng: inout SeededGenerator
    ) -> [PreparedQuestion] {
        let levels = levels.isEmpty ? [1] : levels
        // How many questions each level gets: round-robin, youngest first.
        var wanted: [Int: Int] = [:]
        for index in 0..<count { wanted[levels[index % levels.count], default: 0] += 1 }
        var avoid = recentlyUsed
        var taken: Set<String> = []
        var byLevel: [Int: [PreparedQuestion]] = [:]
        for level in levels where byLevel[level] == nil {
            let difficulty = TriviaDifficulty(rawValue: min(max(level, 1), 3)) ?? .easy
            // Recently asked questions rank lower, and ones taken for another level are out.
            let pool = packs.map { pack in
                var pack = pack
                pack.questions.removeAll { taken.contains("\(pack.id)/\($0.id)") }
                return pack
            }
            let picked = pick(from: pool, count: wanted[level] ?? 0, topic: topic, crowd: crowd, difficulty: difficulty, avoiding: avoid, using: &rng)
            taken.formUnion(picked.map(\.key))
            avoid.formUnion(picked.map(\.key))
            byLevel[level] = picked
        }
        var result: [PreparedQuestion] = []
        var next: [Int: Int] = [:]
        for index in 0..<count {
            let level = levels[index % levels.count]
            let position = next[level, default: 0]
            guard let list = byLevel[level], position < list.count else { continue }
            let question = list[position]
            next[level] = position + 1
            var labeled = question
            let age = AgeBand.kidsLevelLabel(question.level)
            labeled.category = question.category.map { "\(age) · \($0)" } ?? age
            result.append(labeled)
        }
        return result
    }
}

