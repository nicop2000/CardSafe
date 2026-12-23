import Foundation
import Testing
@testable import CardSafe

@Suite("Expiration")
struct ExpirationTests {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    @Test("Formats as MM/YY")
    func shortDisplay() {
        #expect(Expiration(month: 3, year: 2031).shortDisplay == "03/31")
    }

    @Test("A card is valid through the last day of its month")
    func validThroughItsMonth() {
        let expiration = Expiration(month: 6, year: 2027)
        #expect(expiration.status(on: date(2027, 6, 30), calendar: calendar) == .expiringSoon)
        #expect(expiration.status(on: date(2027, 7, 1), calendar: calendar) == .expired)
    }

    @Test("Warns from two months before the expiration month")
    func expiringSoon() {
        let expiration = Expiration(month: 1, year: 2028)
        #expect(expiration.status(on: date(2027, 10, 31), calendar: calendar) == .valid)
        #expect(expiration.status(on: date(2027, 11, 1), calendar: calendar) == .expiringSoon)
    }
}
