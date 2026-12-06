import Foundation

/// Keeps the After Dark crowd behind a grown-up's PIN, on the TV.
///
/// - Until a grown-up sets it up, After Dark doesn't exist: the TV's Crowd dropdown only
///   offers Family and Kids. Setting it up takes a grown-up check (`GrownUpCheck`), then a 4-digit PIN.
///   So a kid who finds the app first can't pick After Dark, and has to get past the check
///   before they could choose the PIN.
/// - Every switch to After Dark asks for the PIN (only when it's picked from the dropdown,
///   never while passing other choices). Phones never switch to After Dark; only the
///   TV can, with the PIN. Leaving After Dark never needs it.
/// - Forgot the PIN: Grown-ups ▸ Reset PIN goes through the grown-up check again.
/// - Five wrong PINs lock it for a minute, doubling each time after that (up to 30 minutes).
///
/// The PIN is stored as a salted hash in the TV's `UserDefaults`, never in the clear, and never
/// leaves the TV.
public struct AfterDarkLock {
    public static let pinLength = 4
    public static let attemptsBeforeLockout = 5
    public static let firstLockout: TimeInterval = 60
    public static let longestLockout: TimeInterval = 30 * 60

    public enum Attempt: Equatable, Sendable {
        case unlocked
        /// Wrong PIN; `remaining` more tries before a lockout.
        case wrong(remaining: Int)
        /// Too many wrong PINs: try again at `until` (same clock as `now`).
        case lockedOut(until: Date)
        /// No PIN set yet: run setup instead.
        case notSetUp
    }

    private static let hashKey = "afterDarkPINHash"
    private static let saltKey = "afterDarkPINSalt"
    private static let failuresKey = "afterDarkPINFailures"
    private static let lockoutsKey = "afterDarkPINLockouts"
    private static let lockedUntilKey = "afterDarkPINLockedUntil"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Whether a grown-up has set up After Dark (and so whether it's offered at all).
    public var isSetUp: Bool { defaults.string(forKey: Self.hashKey) != nil }

    /// A PIN is exactly four digits.
    public static func isValid(_ pin: String) -> Bool {
        pin.count == pinLength && pin.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Sets (or replaces) the PIN. Call only after a grown-up check, or after the old PIN.
    /// Returns false, changing nothing, if `pin` isn't four digits.
    @discardableResult
    public func setPIN(_ pin: String) -> Bool {
        guard Self.isValid(pin) else { return false }
        let salt = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        defaults.set(salt, forKey: Self.saltKey)
        defaults.set(Self.hash(pin, salt: salt), forKey: Self.hashKey)
        clearFailures()
        defaults.removeObject(forKey: Self.lockoutsKey)
        return true
    }

    /// Turns After Dark off for this TV: forgets the PIN, and After Dark is hidden until a
    /// grown-up sets it up again.
    public func remove() {
        for key in [Self.hashKey, Self.saltKey, Self.failuresKey, Self.lockoutsKey, Self.lockedUntilKey] {
            defaults.removeObject(forKey: key)
        }
    }

    /// When the current lockout ends, if there is one.
    public func lockedUntil(now: Date = Date()) -> Date? {
        let until = defaults.double(forKey: Self.lockedUntilKey)
        guard until > 0, now.timeIntervalSince1970 < until else { return nil }
        return Date(timeIntervalSince1970: until)
    }

    /// Checks a PIN typed on the TV. Counts wrong ones toward a lockout.
    public func check(_ pin: String, now: Date = Date()) -> Attempt {
        guard isSetUp, let salt = defaults.string(forKey: Self.saltKey) else { return .notSetUp }
        if let until = lockedUntil(now: now) { return .lockedOut(until: until) }
        if Self.hash(pin, salt: salt) == defaults.string(forKey: Self.hashKey) {
            clearFailures()
            defaults.removeObject(forKey: Self.lockoutsKey)
            return .unlocked
        }
        let failures = defaults.integer(forKey: Self.failuresKey) + 1
        guard failures >= Self.attemptsBeforeLockout else {
            defaults.set(failures, forKey: Self.failuresKey)
            return .wrong(remaining: Self.attemptsBeforeLockout - failures)
        }
        let lockouts = defaults.integer(forKey: Self.lockoutsKey)
        let length = min(Self.longestLockout, Self.firstLockout * pow(2, Double(lockouts)))
        let until = now.addingTimeInterval(length)
        defaults.set(lockouts + 1, forKey: Self.lockoutsKey)
        defaults.set(until.timeIntervalSince1970, forKey: Self.lockedUntilKey)
        defaults.removeObject(forKey: Self.failuresKey)
        return .lockedOut(until: until)
    }

    private func clearFailures() {
        defaults.removeObject(forKey: Self.failuresKey)
        defaults.removeObject(forKey: Self.lockedUntilKey)
    }

    static func hash(_ pin: String, salt: String) -> String {
        SHA1.digest(Data("ruckus-after-dark|\(salt)|\(pin)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// A question that a grown-up can answer in a few seconds and a young kid can't: a
/// multiplication written out in words ("What is twenty-three times seven?"), answered with
/// digits. Modeled on Apple's parental gates. A new question every time, and after each
/// wrong answer, so guessing doesn't help.
///
/// It keeps out young kids, not a determined 12-year-old; the PIN is what guards After Dark
/// once it's set up.
public struct GrownUpCheck: Equatable, Sendable {
    public let left: Int
    public let right: Int

    public init(left: Int, right: Int) {
        self.left = left
        self.right = right
    }

    /// 13–29 times 6–9: never a times-table fact a kid has memorized.
    public static func random<G: RandomNumberGenerator>(using generator: inout G) -> GrownUpCheck {
        var left = Int.random(in: 13...29, using: &generator)
        if left == 20 { left = 21 } // "twenty times…" is too easy
        return GrownUpCheck(left: left, right: Int.random(in: 6...9, using: &generator))
    }

    public static func random() -> GrownUpCheck {
        var generator = SystemRandomNumberGenerator()
        return random(using: &generator)
    }

    public var answer: Int { left * right }

    /// "What is twenty-three times seven?"
    public var question: String {
        "What is \(Self.words(left)) times \(Self.words(right))?"
    }

    /// Whether `typed` is the answer, ignoring spaces.
    public func accepts(_ typed: String) -> Bool {
        Int(typed.filter { !$0.isWhitespace }) == answer
    }

    /// 0–99 in words: "seven", "thirteen", "twenty-three".
    static func words(_ number: Int) -> String {
        let ones = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
                    "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
                    "seventeen", "eighteen", "nineteen"]
        let tens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]
        guard (0..<100).contains(number) else { return String(number) }
        if number < 20 { return ones[number] }
        let unit = number % 10
        return tens[number / 10] + (unit == 0 ? "" : "-" + ones[unit])
    }
}

public extension Crowd {
    /// What the TV's Crowd dropdown offers, in order: Family, Kids, then After Dark once a
    /// grown-up has set it up. Picking After Dark asks for the PIN.
    static func menuChoices(afterDarkAvailable: Bool) -> [Crowd] {
        afterDarkAvailable ? [.family, .kids, .afterDark] : [.family, .kids]
    }

    /// The crowd the leader's phone goes to next with its Crowd button. Phones skip After
    /// Dark (`afterDarkAvailable` false); leaving it is always allowed.
    func next(afterDarkAvailable: Bool) -> Crowd {
        let candidate = next
        return candidate == .afterDark && !afterDarkAvailable ? candidate.next : candidate
    }
}
