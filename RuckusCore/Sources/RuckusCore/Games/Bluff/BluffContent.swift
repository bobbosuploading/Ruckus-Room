import Foundation

/// A pack of obscure-but-true questions for Bluff Stuff, as stored in `Content/bluff/*.json`.
/// See `Content/README.md`.
public struct BluffPack: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    /// "family" (missing means family) or "afterDark".
    public var rating: Crowd?
    public var questions: [BluffQuestion]

    public init(id: String, title: String, rating: Crowd? = nil, questions: [BluffQuestion]) {
        self.id = id
        self.title = title
        self.rating = rating
        self.questions = questions
    }

    /// Problems that would break a game: no questions, a missing blank, empty or long answers,
    /// duplicates.
    public var problems: [String] {
        var problems: [String] = []
        if questions.isEmpty { problems.append("\(id): no questions") }
        var seen: Set<String> = []
        for question in questions {
            let key = GuessMatcher.normalize(question.prompt)
            if key.isEmpty { problems.append("\(id): empty prompt") }
            if !seen.insert(key).inserted { problems.append("\(id): duplicate \"\(question.prompt)\"") }
            if !question.prompt.contains("____") { problems.append("\(id): no ____ blank in \"\(question.prompt)\"") }
            if question.prompt.count > 160 { problems.append("\(id): prompt over 160 characters: \"\(question.prompt)\"") }
            if GuessMatcher.normalize(question.answer).isEmpty { problems.append("\(id): empty answer for \"\(question.prompt)\"") }
            if question.answer.count > BluffGame.maxAnswerLength { problems.append("\(id): answer over \(BluffGame.maxAnswerLength) characters: \"\(question.answer)\"") }
        }
        return problems
    }

    public static func loadAll(from directory: URL) -> [BluffPack] {
        loadPacks(from: directory, label: "Bluff") { (pack: BluffPack) in pack.problems }
    }
}

public struct BluffQuestion: Codable, Sendable, Equatable {
    /// The question with a "____" where the answer goes.
    public var prompt: String
    /// The true answer, as it reads in the blank.
    public var answer: String
    /// Other ways of writing the true answer, so a player who types it is told to write a fake.
    public var alternates: [String]?

    public init(prompt: String, answer: String, alternates: [String]? = nil) {
        self.prompt = prompt
        self.answer = answer
        self.alternates = alternates
    }

    /// Whether `text` is (close enough to) the true answer.
    public func isTrue(_ text: String) -> Bool {
        ([answer] + (alternates ?? [])).contains { AnswerGrouper.same($0, text) }
    }
}

/// A question picked for a game, with where it came from.
public struct PreparedBluff: Sendable, Equatable {
    /// "packID/index".
    public var key: String
    public var question: BluffQuestion

    public init(key: String, question: BluffQuestion) {
        self.key = key
        self.question = question
    }

    /// Picks `count` questions for `crowd`, fresh ones first. After Dark leans two to one
    /// After Dark, like the party prompts.
    public static func pick(from packs: [BluffPack], count: Int, crowd: Crowd, avoiding recentlyUsed: Set<String> = [], using rng: inout SeededGenerator) -> [PreparedBluff] {
        let playable = packs.filter { crowd.allows($0.rating) && $0.rating != .kids }
        func items(_ include: (BluffPack) -> Bool) -> [PreparedBluff] {
            let all = playable.filter(include).flatMap { pack in
                pack.questions.enumerated().map { PreparedBluff(key: "\(pack.id)/\($0.offset)", question: $0.element) }
            }
            return all.filter { !recentlyUsed.contains($0.key) }.shuffled(using: &rng)
                + all.filter { recentlyUsed.contains($0.key) }.shuffled(using: &rng)
        }
        return interleave(
            spicy: crowd == .afterDark ? items { $0.rating == .afterDark } : [],
            tame: items { $0.rating != .afterDark },
            count: count
        )
    }
}

/// Two to one: every third item is a tame one while both lists last.
func interleave<T>(spicy: [T], tame: [T], count: Int) -> [T] {
    var spicy = spicy[...], tame = tame[...]
    var result: [T] = []
    while result.count < count, !(spicy.isEmpty && tame.isEmpty) {
        if result.count % 3 == 2 || spicy.isEmpty, let next = tame.popFirst() ?? spicy.popFirst() {
            result.append(next)
        } else if let next = spicy.popFirst() ?? tame.popFirst() {
            result.append(next)
        }
    }
    return result
}

/// Loads every `*.json` in `directory` as `Pack`, skipping (and logging) files that don't
/// decode or have problems.
func loadPacks<Pack: Decodable>(from directory: URL, label: String, problems: (Pack) -> [String]) -> [Pack] {
    let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
    return files
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
        .compactMap { url in
            do {
                let pack = try JSONDecoder().decode(Pack.self, from: Data(contentsOf: url))
                let found = problems(pack)
                guard found.isEmpty else {
                    print("[\(label)] Skipping \(url.lastPathComponent): \(found.joined(separator: "; "))")
                    return nil
                }
                return pack
            } catch {
                print("[\(label)] Couldn't read \(url.lastPathComponent): \(error)")
                return nil
            }
        }
}
