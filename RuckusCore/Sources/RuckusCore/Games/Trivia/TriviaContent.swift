import Foundation

/// A trivia pack as stored in `Content/trivia/*.json`. See `Content/README.md`.
public struct TriviaPack: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var questions: [TriviaQuestion]

    public init(id: String, title: String, questions: [TriviaQuestion]) {
        self.id = id
        self.title = title
        self.questions = questions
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

    public init(id: String, prompt: String, answers: [String], correct: Int, category: String? = nil) {
        self.id = id
        self.prompt = prompt
        self.answers = answers
        self.correct = correct
        self.category = category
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

    /// Picks `count` questions from all packs, preferring ones not in `recentlyUsed`
    /// (so "Play again" doesn't repeat), and shuffles each question's answers.
    public static func pick(
        from packs: [TriviaPack],
        count: Int,
        avoiding recentlyUsed: Set<String> = [],
        using rng: inout SeededGenerator
    ) -> [PreparedQuestion] {
        let all = packs.flatMap { pack in pack.questions.map { (key: "\(pack.id)/\($0.id)", question: $0) } }
        let fresh = all.filter { !recentlyUsed.contains($0.key) }.shuffled(using: &rng)
        let used = all.filter { recentlyUsed.contains($0.key) }.shuffled(using: &rng)
        return (fresh + used).prefix(count).map { entry in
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
