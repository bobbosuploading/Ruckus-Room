import Foundation

/// A word pack for the drawing game, as stored in `Content/words/*.json`. See `Content/README.md`.
public struct WordPack: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    /// What players pick on the setup screen, e.g. "Animals". Packs sharing a topic are
    /// pooled. Defaults to the title.
    public var topic: String?
    public var words: [DrawingWord]

    public init(id: String, title: String, topic: String? = nil, words: [DrawingWord]) {
        self.id = id
        self.title = title
        self.topic = topic
        self.words = words
    }

    public var topicName: String { topic ?? title }

    /// Every topic across packs, in a stable order.
    public static func topics(in packs: [WordPack]) -> [String] {
        var seen: Set<String> = []
        return packs.map(\.topicName).filter { seen.insert($0).inserted }.sorted()
    }

    /// Problems that would break a game: empty words, bad difficulty, duplicates.
    public var problems: [String] {
        var problems: [String] = []
        if words.isEmpty { problems.append("\(id): no words") }
        var seen: Set<String> = []
        for word in words {
            let key = GuessMatcher.normalize(word.word)
            if key.isEmpty {
                problems.append("\(id): empty word")
                continue
            }
            if !seen.insert(key).inserted {
                problems.append("\(id)/\(word.word): duplicate word")
            }
            if let difficulty = word.difficulty, !(1...3).contains(difficulty) {
                problems.append("\(id)/\(word.word): difficulty must be 1, 2 or 3")
            }
            if word.word.count > 30 {
                problems.append("\(id)/\(word.word): longer than 30 characters")
            }
        }
        return problems
    }

    /// Loads every `*.json` in `directory`, skipping (and logging) files that don't decode
    /// or have problems.
    public static func loadAll(from directory: URL) -> [WordPack] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                do {
                    let pack = try JSONDecoder().decode(WordPack.self, from: Data(contentsOf: url))
                    let problems = pack.problems
                    guard problems.isEmpty else {
                        print("[Words] Skipping \(url.lastPathComponent): \(problems.joined(separator: "; "))")
                        return nil
                    }
                    return pack
                } catch {
                    print("[Words] Couldn't read \(url.lastPathComponent): \(error)")
                    return nil
                }
            }
    }
}

public struct DrawingWord: Codable, Sendable, Equatable {
    public var word: String
    /// 1 easy, 2 medium, 3 hard. Missing means easy.
    public var difficulty: Int?
    /// Other spellings that also count as right, e.g. "doughnut" for "donut".
    public var alternates: [String]?

    public init(word: String, difficulty: Int? = nil, alternates: [String]? = nil) {
        self.word = word
        self.difficulty = difficulty
        self.alternates = alternates
    }

    public var level: Int { difficulty ?? 1 }
}

/// A word offered to the drawer, with where it came from.
public struct PreparedWord: Sendable, Equatable {
    /// "packID/word", unique across packs.
    public var key: String
    public var word: String
    public var alternates: [String]
    public var level: Int

    public init(key: String, word: String, alternates: [String] = [], level: Int = 1) {
        self.key = key
        self.word = word
        self.alternates = alternates
        self.level = level
    }

    /// Picks `count` words from the packs (all topics if `topic` is nil). Prefers words not in
    /// `recentlyUsed`, then the chosen difficulty, then the nearest one, so a small pack still
    /// fills a game.
    public static func pick(
        from packs: [WordPack],
        count: Int,
        topic: String? = nil,
        difficulty: TriviaDifficulty = .mixed,
        avoiding recentlyUsed: Set<String> = [],
        using rng: inout SeededGenerator
    ) -> [PreparedWord] {
        var seen: Set<String> = []
        let all = packs
            .filter { topic == nil || $0.topicName == topic }
            .flatMap { pack in
                pack.words.map {
                    PreparedWord(key: "\(pack.id)/\($0.word)", word: $0.word, alternates: $0.alternates ?? [], level: $0.level)
                }
            }
            // The same word in two packs is offered once.
            .filter { seen.insert(GuessMatcher.normalize($0.word)).inserted }
        func rank(_ word: PreparedWord) -> Int {
            let used = recentlyUsed.contains(word.key) ? 10 : 0
            let distance = difficulty == .mixed ? 0 : abs(word.level - difficulty.rawValue)
            return used + distance
        }
        // Shuffle first, then a stable sort by rank keeps the order random within each rank.
        return Array(
            all.shuffled(using: &rng)
                .enumerated()
                .sorted { a, b in
                    let ra = rank(a.element), rb = rank(b.element)
                    return ra != rb ? ra < rb : a.offset < b.offset
                }
                .map(\.element)
                .prefix(count)
        )
    }
}

/// Decides whether a typed guess matches the secret word. Ignores case, accents, spaces and
/// punctuation, and forgives one typo in words of 5 letters or more.
public enum GuessMatcher {
    public enum Verdict: Equatable, Sendable {
        case correct, close, wrong
    }

    /// Lowercased letters and digits only, accents removed: "Traffic  Jam!" → "trafficjam".
    public static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        return String(String.UnicodeScalarView(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })).lowercased()
    }

    public static func judge(_ guess: String, against word: String, alternates: [String] = []) -> Verdict {
        let typed = normalize(guess)
        guard !typed.isEmpty else { return .wrong }
        var best = Verdict.wrong
        for answer in [word] + alternates {
            let target = normalize(answer)
            guard !target.isEmpty else { continue }
            if typed == target { return .correct }
            let distance = levenshtein(typed, target, limit: 3)
            if target.count >= 5, distance <= 1 { return .correct }
            // "So close": a letter or two off, or most of a two-word answer.
            let closeLimit = target.count >= 6 ? 2 : 1
            if distance <= closeLimit || (target.count >= 6 && typed.count >= 4 && target.contains(typed)) {
                best = .close
            }
        }
        return best
    }

    /// Edit distance (insert, delete, substitute), stopping early once it exceeds `limit`.
    public static func levenshtein(_ a: String, _ b: String, limit: Int = .max) -> Int {
        let a = Array(a), b = Array(b)
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            var rowMin = current[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                rowMin = min(rowMin, current[j])
            }
            if rowMin > limit { return limit + 1 }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    /// The word as blanks with some letters shown: "light house" with [0] revealed → "L _ _ _ _   _ _ _ _ _".
    /// Spaces and punctuation are always shown. `revealed` indexes letters only.
    public static func hint(for word: String, revealed: Set<Int>) -> String {
        var letterIndex = 0
        var parts: [String] = []
        for character in word.uppercased() {
            if character == " " {
                parts.append(" ")
            } else if character.isLetter || character.isNumber {
                parts.append(revealed.contains(letterIndex) ? String(character) : "_")
                letterIndex += 1
            } else {
                parts.append(String(character))
            }
        }
        return parts.joined(separator: " ")
    }

    /// How many letters (and digits) the word has; hint indexes run 0..<count.
    public static func letterCount(_ word: String) -> Int {
        word.filter { $0.isLetter || $0.isNumber }.count
    }
}
