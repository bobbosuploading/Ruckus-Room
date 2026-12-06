import Foundation
import Testing
@testable import RuckusCore

@Suite("After Dark lock")
struct AfterDarkLockTests {
    /// A fresh, empty store per test.
    static func freshLock() -> AfterDarkLock {
        let name = "AfterDarkLockTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return AfterDarkLock(defaults: defaults)
    }

    @Test func hiddenUntilAGrownUpSetsItUp() {
        let lock = Self.freshLock()
        #expect(!lock.isSetUp)
        #expect(lock.check("1234") == .notSetUp)
        // The TV's Crowd dropdown leaves After Dark out until then, and phones always skip it.
        #expect(Crowd.menuChoices(afterDarkAvailable: false) == [.family, .kids])
        #expect(Crowd.menuChoices(afterDarkAvailable: true) == [.family, .kids, .afterDark])
        #expect(Crowd.family.next(afterDarkAvailable: false) == .kids)
        #expect(Crowd.family.next(afterDarkAvailable: true) == .afterDark)
        #expect(Crowd.kids.next(afterDarkAvailable: false) == .family)
        #expect(Crowd.afterDark.next(afterDarkAvailable: false) == .kids, "Leaving After Dark is always allowed")
    }

    @Test func pinUnlocksAndWrongPINsDont() {
        let lock = Self.freshLock()
        #expect(!lock.setPIN("12a4"))
        #expect(!lock.setPIN("123"))
        #expect(!lock.setPIN("12345"))
        #expect(!lock.isSetUp)
        #expect(lock.setPIN("2580"))
        #expect(lock.isSetUp)
        #expect(lock.check("2580") == .unlocked)
        #expect(lock.check("0000") == .wrong(remaining: 4))
        #expect(lock.check("2580") == .unlocked, "A right PIN clears the wrong count")
        #expect(lock.check("1111") == .wrong(remaining: 4))
    }

    @Test func pinIsNotStoredInTheClear() {
        let name = "AfterDarkLockTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        let lock = AfterDarkLock(defaults: defaults)
        lock.setPIN("2580")
        let stored = defaults.dictionaryRepresentation().values.compactMap { $0 as? String }
        #expect(!stored.contains { $0.contains("2580") })
        defaults.removePersistentDomain(forName: name)
    }

    @Test func tooManyWrongPINsLockItOutLongerEachTime() {
        let lock = Self.freshLock()
        lock.setPIN("2580")
        let start = Date(timeIntervalSince1970: 1_000_000)
        for remaining in (1...4).reversed() {
            #expect(lock.check("0000", now: start) == .wrong(remaining: remaining))
        }
        let firstUntil = start.addingTimeInterval(AfterDarkLock.firstLockout)
        #expect(lock.check("0000", now: start) == .lockedOut(until: firstUntil))
        // Even the right PIN waits out the lockout.
        #expect(lock.check("2580", now: start.addingTimeInterval(30)) == .lockedOut(until: firstUntil))
        // After it, five more wrong ones lock it for twice as long.
        let later = firstUntil.addingTimeInterval(1)
        #expect(lock.lockedUntil(now: later) == nil)
        for _ in 1...4 { _ = lock.check("0000", now: later) }
        #expect(lock.check("0000", now: later) == .lockedOut(until: later.addingTimeInterval(AfterDarkLock.firstLockout * 2)))
        // The right PIN afterwards resets everything.
        let muchLater = later.addingTimeInterval(AfterDarkLock.longestLockout)
        #expect(lock.check("2580", now: muchLater) == .unlocked)
        #expect(lock.check("0000", now: muchLater) == .wrong(remaining: 4))
    }

    @Test func resetAndRemove() {
        let lock = Self.freshLock()
        lock.setPIN("2580")
        lock.setPIN("1397") // Forgot PIN: after a grown-up check, a new one replaces it.
        #expect(lock.check("2580") == .wrong(remaining: 4))
        #expect(lock.check("1397") == .unlocked)
        lock.remove()
        #expect(!lock.isSetUp)
        #expect(lock.check("1397") == .notSetUp)
    }

    @Test func grownUpCheckIsAWordyMultiplication() {
        var generator = SeededGenerator(seed: 42)
        for _ in 0..<200 {
            let check = GrownUpCheck.random(using: &generator)
            #expect((13...29).contains(check.left) && check.left != 20)
            #expect((6...9).contains(check.right))
            #expect(check.accepts("\(check.answer)"))
            #expect(check.accepts(" \(check.answer) "))
            #expect(!check.accepts("\(check.answer + 1)"))
            #expect(!check.accepts(""))
            #expect(!check.question.contains { $0.isNumber }, "Numbers are written in words")
        }
        #expect(GrownUpCheck(left: 23, right: 7).question == "What is twenty-three times seven?")
        #expect(GrownUpCheck(left: 13, right: 9).question == "What is thirteen times nine?")
        #expect(GrownUpCheck.words(40) == "forty")
    }
}
