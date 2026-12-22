import Testing
@testable import CardSafe

@Suite("Password strength")
struct PasswordStrengthTests {
    @Test("Rates passwords by length, variety and obvious patterns", arguments: [
        ("1234567", PasswordStrength.tooShort),
        ("48215937", .weak),
        ("12345678", .weak),
        ("aaaaaaaaaaaa", .weak),
        ("Passwort2026!", .weak),
        ("sommerwind", .weak),
        ("kicker48", .fair),
        ("blauerhimmel", .fair),
        ("4821593706142857", .fair),
        ("Kicker-4821", .strong),
        ("tisch lampe wolke", .strong),
    ])
    func rating(password: String, expected: PasswordStrength) {
        #expect(PasswordStrength(password) == expected)
    }
}
