import Testing
@testable import CardSafe

@Suite("Names of the keychain items")
struct StorageNameTests {
    @Test("The App Store app keeps the names its items are stored under", arguments: [
        "de.petersen.nico.cardsafe", "de.petersen.nico.cardsafe.watchkitapp", nil])
    func production(bundleIdentifier: String?) {
        let name = StorageName(bundleIdentifier: bundleIdentifier)
        #expect(name.base == "CardSafe")
        #expect(name("secret") == "CardSafe.secret")
    }

    @Test("The development app can be told apart", arguments: [
        "de.petersen.nico.cardsafe.dev", "de.petersen.nico.cardsafe.dev.watchkitapp"])
    func development(bundleIdentifier: String) {
        let name = StorageName(bundleIdentifier: bundleIdentifier)
        #expect(name.base == "CardSafe Dev")
        #expect(name("secret") == "CardSafe Dev.secret")
    }
}
