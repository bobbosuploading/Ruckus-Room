import Foundation

/// A word pack for the drawing game, as stored in `Content/words/*.json`. See `Content/README.md`.
public struct WordPack: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    /// What players pick on the setup screen, e.g. "Animals". Packs sharing a topic are
    /// pooled. Defaults to the title.
    public var topic: String?
    /// False keeps the pack out of "Mix of everything" (e.g. the Kids packs); it's only
    /// played when its topic is picked. Missing means true.
    public var inMix: Bool?
    /// Who it's for: "kids", "family" (missing means family) or "afterDark". After Dark packs
    /// are only played when the TV's crowd is After Dark; the Kids crowd plays kids packs only.
    /// In kids packs, difficulty means age: 1 is 4–6, 2 is 7–9, 3 is 10–12.
    public var rating: Crowd?
    public var words: [DrawingWord]

    public init(id: String, title: String, topic: String? = nil, inMix: Bool? = nil, rating: Crowd? = nil, words: [DrawingWord]) {
        self.id = id
        self.title = title
        self.topic = topic
        self.inMix = inMix
        self.rating = rating
        self.words = words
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
    public static func topics(in packs: [WordPack], crowd: Crowd = .family) -> [String] {
        var seen: Set<String> = []
        return packs
            .filter { crowd.allows($0.rating) }
            .map(\.topicName)
            .filter { seen.insert($0).inserted }
            .sorted()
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
    /// The pack's topic, e.g. "Food". Shown to guessers when topics are mixed.
    public var topic: String?

    public init(key: String, word: String, alternates: [String] = [], level: Int = 1, topic: String? = nil) {
        self.key = key
        self.word = word
        self.alternates = alternates
        self.level = level
        self.topic = topic
    }

    /// Picks `count` words from the packs (all topics if `topic` is nil). Prefers words not in
    /// `recentlyUsed`, then the chosen difficulty, then the nearest one, so a small pack still
    /// fills a game.
    public static func pick(
        from packs: [WordPack],
        count: Int,
        topic: String? = nil,
        crowd: Crowd = .family,
        difficulty: TriviaDifficulty = .mixed,
        avoiding recentlyUsed: Set<String> = [],
        using rng: inout SeededGenerator
    ) -> [PreparedWord] {
        var seen: Set<String> = []
        let all = packs
            .filter { $0.isPlayed(for: topic, crowd: crowd) }
            .flatMap { pack in
                pack.words.map {
                    PreparedWord(key: "\(pack.id)/\($0.word)", word: $0.word, alternates: $0.alternates ?? [], level: $0.level, topic: pack.topicName)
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

    /// `forgiving` is kid mode: spelled-like-it-sounds guesses ("elefant", "jiraf", "kat"),
    /// swapped letters, a plural, and more typos all count. See `forgivingJudge`.
    public static func judge(_ guess: String, against word: String, alternates: [String] = [], forgiving: Bool = false) -> Verdict {
        let strict = strictJudge(guess, against: word, alternates: alternates)
        guard forgiving, strict != .correct else { return strict }
        let kid = forgivingJudge(guess, against: word, alternates: alternates)
        return kid == .wrong ? strict : kid
    }

    private static func strictJudge(_ guess: String, against word: String, alternates: [String]) -> Verdict {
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

    /// Kid mode. Right when the guess starts with the same sound and is spelled the way the
    /// word sounds (same `soundKey`), or is within a few typos counting a swapped pair as one:
    /// none for 3-letter words, one up to 6 letters, two from 7. A plural ("cats" for "cat")
    /// is fine. Close is looser still.
    static func forgivingJudge(_ guess: String, against word: String, alternates: [String]) -> Verdict {
        let typed = normalize(guess)
        guard !typed.isEmpty else { return .wrong }
        var best = Verdict.wrong
        for answer in [word] + alternates {
            let target = normalize(answer)
            guard target.count >= 2 else { continue }
            var attempt = typed
            // "cats" or "foxes" for "cat" / "fox".
            if !target.hasSuffix("s"), attempt.count > target.count {
                if attempt.hasSuffix("es"), attempt.count == target.count + 2 { attempt.removeLast(2) }
                else if attempt.hasSuffix("s"), attempt.count == target.count + 1 { attempt.removeLast() }
            }
            if attempt == target { return .correct }
            let typedSound = soundKey(attempt), targetSound = soundKey(target)
            let distance = transpositionDistance(attempt, target, limit: 4)
            // Kids nearly always get the first sound right (and the hint shows the first
            // letter), so a different start ("fish" for "dish") is a different word.
            if typedSound.first == targetSound.first {
                let typoLimit = target.count <= 3 ? 0 : target.count <= 6 ? 1 : 2
                if distance <= typoLimit { return .correct }
                if target.count >= 3, typedSound == targetSound { return .correct }
                if target.count >= 5, targetSound.count >= 3,
                   transpositionDistance(typedSound, targetSound, limit: 2) <= 1 {
                    return .correct
                }
            }
            // So close: a few letters off, or the start of the word.
            let closeLimit = target.count <= 3 ? 1 : target.count <= 5 ? 2 : 3
            if distance <= closeLimit
                || (target.count >= 4 && attempt.count >= 3 && target.hasPrefix(attempt))
                || (target.count >= 4 && typedSound.first == targetSound.first
                    && transpositionDistance(typedSound, targetSound, limit: 3) <= 2) {
                best = .close
            }
        }
        return best
    }

    /// A rough "sounds like" key for kid spelling: hard C/CK/Q become K, soft C and Z become
    /// S, PH becomes F, silent starts (KN, WR) drop, doubled letters collapse, and vowels
    /// (and Y) after the first letter drop. "elephant" and "elefent" both give "elfnt".
    public static func soundKey(_ text: String) -> String {
        var s = normalize(text)
        guard !s.isEmpty else { return "" }
        for (prefix, replacement) in [("kn", "n"), ("wr", "r"), ("wh", "w"), ("ps", "s")] where s.hasPrefix(prefix) {
            s = replacement + s.dropFirst(prefix.count)
        }
        let rules: [(String, String)] = [
            ("tch", "ch"), ("ph", "f"), ("gh", "g"), ("ck", "k"), ("qu", "kw"), ("q", "k"), ("x", "ks"),
            ("ce", "se"), ("ci", "si"), ("cy", "sy"), ("c", "k"), ("z", "s"), ("dge", "j"),
            ("ge", "je"), ("gi", "ji"),
        ]
        for (from, to) in rules { s = s.replacingOccurrences(of: from, with: to) }
        var collapsed: [Character] = []
        for character in s where character != collapsed.last { collapsed.append(character) }
        guard let first = collapsed.first else { return "" }
        let vowels: Set<Character> = ["a", "e", "i", "o", "u", "y"]
        var key = String(first)
        for character in collapsed.dropFirst() where !vowels.contains(character) {
            if key.last != character { key.append(character) }
        }
        return key
    }

    /// Edit distance where swapping two neighboring letters ("frgo" for "frog") counts as one.
    public static func transpositionDistance(_ a: String, _ b: String, limit: Int = .max) -> Int {
        let a = Array(a), b = Array(b)
        if abs(a.count - b.count) > limit { return limit + 1 }
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var d = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 0...a.count { d[i][0] = i }
        for j in 0...b.count { d[0][j] = j }
        for i in 1...a.count {
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                d[i][j] = min(d[i - 1][j] + 1, d[i][j - 1] + 1, d[i - 1][j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
                    d[i][j] = min(d[i][j], d[i - 2][j - 2] + 1)
                }
            }
        }
        return d[a.count][b.count]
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
