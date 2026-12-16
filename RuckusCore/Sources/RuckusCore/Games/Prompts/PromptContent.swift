import Foundation

/// Which party-prompt game a prompt pack is for.
public enum PromptGameKind: String, Codable, Sendable, CaseIterable {
    /// Face Off: two players answer, the room votes for the funnier one.
    case faceOff
    /// Same Brain: everyone answers, score for matching the crowd.
    case sameBrain
    /// Who's Most Likely: everyone votes for a player.
    case mostLikely
}

/// A pack of prompts for the party-prompt games, as stored in `Content/prompts/*.json`.
/// See `Content/README.md`.
public struct PromptPack: Codable, Sendable, Equatable {
    public var id: String
    public var title: String
    public var game: PromptGameKind
    /// "family" (missing means family), "afterDark" or "kids", like trivia and word packs.
    public var rating: Crowd?
    public var prompts: [String]

    public init(id: String, title: String, game: PromptGameKind, rating: Crowd? = nil, prompts: [String]) {
        self.id = id
        self.title = title
        self.game = game
        self.rating = rating
        self.prompts = prompts
    }

    /// Longest prompt the TV is laid out for.
    public static let maxPromptLength = 140

    /// Problems that would break a game: no prompts, empty or overlong prompts, duplicates.
    public var problems: [String] {
        var problems: [String] = []
        if prompts.isEmpty { problems.append("\(id): no prompts") }
        var seen: Set<String> = []
        for prompt in prompts {
            let key = GuessMatcher.normalize(prompt)
            if key.isEmpty {
                problems.append("\(id): empty prompt")
                continue
            }
            if !seen.insert(key).inserted { problems.append("\(id): duplicate prompt \"\(prompt)\"") }
            if prompt.count > Self.maxPromptLength {
                problems.append("\(id): longer than \(Self.maxPromptLength) characters: \"\(prompt)\"")
            }
        }
        return problems
    }

    /// Loads every `*.json` in `directory`, skipping (and logging) files that don't decode
    /// or have problems.
    public static func loadAll(from directory: URL) -> [PromptPack] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files
            .filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                do {
                    let pack = try JSONDecoder().decode(PromptPack.self, from: Data(contentsOf: url))
                    let problems = pack.problems
                    guard problems.isEmpty else {
                        print("[Prompts] Skipping \(url.lastPathComponent): \(problems.joined(separator: "; "))")
                        return nil
                    }
                    return pack
                } catch {
                    print("[Prompts] Couldn't read \(url.lastPathComponent): \(error)")
                    return nil
                }
            }
    }
}

/// A prompt picked for a game, with where it came from.
public struct PreparedPrompt: Sendable, Equatable {
    /// "packID/index", unique across packs.
    public var key: String
    public var text: String
    /// True for After Dark prompts (the TV can tint them).
    public var isAfterDark: Bool

    public init(key: String, text: String, isAfterDark: Bool = false) {
        self.key = key
        self.text = text
        self.isAfterDark = isAfterDark
    }

    /// Picks `count` prompts for `game` and `crowd`, preferring ones not in `recentlyUsed`.
    /// After Dark mixes its own packs with the family ones, leaning about two to one After Dark.
    public static func pick(
        from packs: [PromptPack],
        game: PromptGameKind,
        count: Int,
        crowd: Crowd,
        avoiding recentlyUsed: Set<String> = [],
        using rng: inout SeededGenerator
    ) -> [PreparedPrompt] {
        let playable = packs.filter { $0.game == game && crowd.allows($0.rating) && (crowd == .kids || $0.rating != .kids) }
        func prompts(where include: (PromptPack) -> Bool) -> [PreparedPrompt] {
            playable.filter(include).flatMap { pack in
                pack.prompts.enumerated().map {
                    PreparedPrompt(key: "\(pack.id)/\($0.offset)", text: $0.element, isAfterDark: pack.rating == .afterDark)
                }
            }
        }
        // Fresh ones first (shuffled), then recently used ones (shuffled) to fill up.
        func ordered(_ list: [PreparedPrompt]) -> [PreparedPrompt] {
            list.filter { !recentlyUsed.contains($0.key) }.shuffled(using: &rng)
                + list.filter { recentlyUsed.contains($0.key) }.shuffled(using: &rng)
        }
        guard crowd == .afterDark else {
            return Array(ordered(prompts { _ in true }).prefix(count))
        }
        var spicy = ordered(prompts { $0.rating == .afterDark })[...]
        var tame = ordered(prompts { $0.rating != .afterDark })[...]
        var result: [PreparedPrompt] = []
        while result.count < count, !(spicy.isEmpty && tame.isEmpty) {
            // Every third prompt is a family one, while both last.
            let wantTame = result.count % 3 == 2
            if wantTame, let next = tame.popFirst() ?? spicy.popFirst() {
                result.append(next)
            } else if let next = spicy.popFirst() ?? tame.popFirst() {
                result.append(next)
            }
        }
        return result
    }
}

/// Groups typed answers that mean the same thing, for Same Brain. Uses the drawing game's
/// forgiving matcher, and also ignores a leading "a", "an" or "the" and a plural "s".
public enum AnswerGrouper {
    /// The comparable core of an answer: "The Pancakes!" → "pancakes" (lowercase letters and
    /// digits, without a leading "a", "an", "the", "some" or "my").
    public static func key(_ answer: String) -> String {
        var words = answer.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if words.count > 1, ["a", "an", "the", "some", "my"].contains(words[0]) { words.removeFirst() }
        return GuessMatcher.normalize(words.joined(separator: " "))
    }

    /// `key` plus its singular guesses: "berries" → berries, berrie, berry; "boxes" → boxes, boxe, box.
    static func forms(_ answer: String) -> Set<String> {
        let key = key(answer)
        guard key.count > 3 else { return key.isEmpty ? [] : [key] }
        var forms: Set<String> = [key]
        if key.hasSuffix("s"), !key.hasSuffix("ss") { forms.insert(String(key.dropLast())) }
        if key.hasSuffix("es") { forms.insert(String(key.dropLast(2))) }
        if key.hasSuffix("ies") { forms.insert(String(key.dropLast(3)) + "y") }
        return forms
    }

    /// Whether two answers count as the same: equal after `forms`, or one typo apart in
    /// answers of 5+ letters.
    public static func same(_ a: String, _ b: String) -> Bool {
        let fa = forms(a), fb = forms(b)
        guard !fa.isEmpty, !fb.isEmpty else { return false }
        if !fa.isDisjoint(with: fb) { return true }
        for x in fa {
            for y in fb where GuessMatcher.judge(x, against: y) == .correct { return true }
        }
        return false
    }

    /// Groups `answers` (player → text). Each group's label is its most common spelling.
    /// Groups are biggest first; ties keep the order the first answer in each arrived.
    public static func group<ID: Hashable>(_ answers: [(ID, String)]) -> [(label: String, members: [ID])] {
        var groups: [(texts: [String], members: [ID])] = []
        for (id, text) in answers where !key(text).isEmpty {
            if let index = groups.firstIndex(where: { group in group.texts.contains { same($0, text) } }) {
                groups[index].texts.append(text)
                groups[index].members.append(id)
            } else {
                groups.append(([text], [id]))
            }
        }
        let labeled = groups.enumerated().map { offset, group -> (offset: Int, label: String, members: [ID]) in
            var counts: [String: Int] = [:]
            var firstSeen: [String: Int] = [:]
            for (index, text) in group.texts.enumerated() {
                let tidy = text.trimmingCharacters(in: .whitespacesAndNewlines)
                counts[tidy, default: 0] += 1
                if firstSeen[tidy] == nil { firstSeen[tidy] = index }
            }
            let label = counts.max { a, b in
                a.value != b.value ? a.value < b.value : firstSeen[a.key]! > firstSeen[b.key]!
            }?.key ?? group.texts[0]
            return (offset, label, group.members)
        }
        return labeled
            .sorted { $0.members.count != $1.members.count ? $0.members.count > $1.members.count : $0.offset < $1.offset }
            .map { ($0.label, $0.members) }
    }
}
