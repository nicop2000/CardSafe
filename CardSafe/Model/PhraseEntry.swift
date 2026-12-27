import Foundation

/// The words of a secret while they are typed into one field.
struct PhraseEntry: Equatable {
    var text = ""

    /// What was typed, with every beginning that can only become one word written out. In this list that
    /// is the case from the fourth letter at the latest. Anything else stays as it was typed.
    var phrase: String {
        Mnemonic.words(in: text).map { typed in
            let matches = Mnemonic.wordList.filter { $0.hasPrefix(typed) }
            return Mnemonic.isWord(typed) || matches.count != 1 ? typed : matches[0]
        }
        .joined(separator: " ")
    }

    /// How many of the words typed so far are in the list.
    var enteredCount: Int {
        Mnemonic.words(in: phrase).filter(Mnemonic.isWord).count
    }

    /// What the user is in the middle of typing, in the form the list has it.
    private var openWord: String? {
        guard let last = text.last, !last.isWhitespace else { return nil }
        return Mnemonic.words(in: text).last
    }

    /// The words that begin the way the one being typed does. Empty once it can only be itself.
    var suggestions: [String] {
        guard let openWord else { return [] }
        let matches = Mnemonic.wordList.filter { $0.hasPrefix(openWord) }
        return matches == [openWord] ? [] : Array(matches.prefix(3))
    }

    /// Puts `word` in place of the one being typed.
    mutating func complete(with word: String) {
        let start = text.lastIndex(where: \.isWhitespace).map(text.index(after:)) ?? text.startIndex
        text.replaceSubrange(start..., with: word + " ")
    }
}
