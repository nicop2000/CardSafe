import Foundation

/// A few words of the recovery sheet that the user names to show that the sheet exists.
struct RecoveryCheck: Hashable {
    static let wordCount = 3

    /// Counted from one, as the sheet numbers its words.
    let positions: [Int]

    static func randomPositions() -> [Int] {
        (1...VaultSecret.wordCount).shuffled().prefix(wordCount).sorted()
    }

    func isPassed(by answers: [String], for secret: VaultSecret) -> Bool {
        let words = secret.words
        return answers.count == positions.count && zip(positions, answers).allSatisfy { position, answer in
            words.indices.contains(position - 1) && Mnemonic.words(in: answer) == [words[position - 1]]
        }
    }
}
