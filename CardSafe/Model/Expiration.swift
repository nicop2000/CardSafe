import Foundation

struct Expiration: Codable, Hashable {
    enum Status {
        case valid
        case expiringSoon
        case expired
    }

    let month: Int
    let year: Int

    /// "03/31"
    var shortDisplay: String {
        String(format: "%02d/%02d", month, year % 100)
    }

    /// A card is usable through the last day of its expiration month.
    func status(on date: Date = .now, calendar: Calendar = .current) -> Status {
        let current = calendar.component(.year, from: date) * 12 + calendar.component(.month, from: date)
        let monthsLeft = (year * 12 + month) - current
        if monthsLeft < 0 { return .expired }
        return monthsLeft <= 2 ? .expiringSoon : .valid
    }
}
