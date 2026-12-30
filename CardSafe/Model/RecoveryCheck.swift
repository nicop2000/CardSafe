import Foundation

/// A few words of the recovery sheet that the user names to show that the sheet exists.
struct RecoveryCheck: Hashable {
    static let wordCount = 3

    /// Counted from one, as the sheet numbers its words.
    let positions: [Int]

    static func randomPositions() -> [Int] {
        (1...VaultSecret.wordCount).shuffled().prefix(wordCount).sorted()
    }

    /// A check made anywhere else than in `randomPositions` could ask for one word three times, or for none.
    private var isWellFormed: Bool {
        positions.count == Self.wordCount && Set(positions).count == Self.wordCount
            && positions.allSatisfy((1...VaultSecret.wordCount).contains)
    }

    func isPassed(by answers: [String], for secret: VaultSecret) -> Bool {
        let words = secret.words
        return isWellFormed && answers.count == positions.count && zip(positions, answers).allSatisfy { position, answer in
            words.indices.contains(position - 1) && Mnemonic.words(in: answer) == [words[position - 1]]
        }
    }
}
