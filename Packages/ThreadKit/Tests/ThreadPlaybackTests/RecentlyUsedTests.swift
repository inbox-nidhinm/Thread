import Testing
@testable import ThreadPlayback

struct RecentlyUsedTests {
    @Test func theOneUsedLongestAgoGoes() {
        var kept = RecentlyUsed<Int, String>(budget: 30)
        for i in 0..<3 { kept.begin(); kept.keep("\(i)", for: i, cost: 10) }
        #expect(kept.count == 3 && kept.cost == 30)
        kept.begin()
        #expect(kept.use(0) == "0")
        kept.begin(); kept.begin()
        kept.keep("3", for: 3, cost: 10)
        #expect(kept.use(1) == nil)
        #expect(kept.use(0) == "0" && kept.use(2) == "2" && kept.use(3) == "3" && kept.cost == 30)
    }

    @Test func whatIsOnScreenStaysOverBudget() {
        var kept = RecentlyUsed<Int, Int>(budget: 10)
        kept.begin()
        for i in 0..<5 { kept.keep(i, for: i, cost: 10) }
        kept.begin()
        for i in 0..<5 { #expect(kept.use(i) == i) }
        kept.keep(9, for: 9, cost: 10)
        #expect(kept.count == 6)
        // Moved on: they go with the next one kept.
        kept.begin(); kept.begin()
        kept.keep(10, for: 10, cost: 10)
        #expect(kept.count == 1 && kept.cost == 10 && kept.use(10) == 10)
    }

    @Test func keptAgainCountsOnce() {
        var kept = RecentlyUsed<Int, Int>(budget: 100)
        kept.keep(1, for: 1, cost: 40); kept.keep(2, for: 1, cost: 30)
        #expect(kept.cost == 30 && kept.use(1) == 2)
        kept.removeAll()
        #expect(kept.cost == 0 && kept.count == 0)
    }
}
