import Foundation

/// The words of a secret while they are typed, one field for each word, numbered as the recovery sheet numbers them.
struct PhraseEntry: Equatable {
    private(set) var words = Array(repeating: "", count: VaultSecret.wordCount)
    /// The field the user is in.
    private(set) var focus: Int?

    // MARK: - What the user does

    /// Takes what the field at `index` holds after an edit. A single word being typed stays where it is.
    /// Anything that ends a word moves on: a space behind it, or several words at once, which are dealt
    /// out over the fields that follow. Words beyond the last field are dropped.
    mutating func edit(_ index: Int, to text: String) {
        guard words.indices.contains(index) else { return }
        let typed = text.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        let isStillTyping = text.last?.isLetter ?? true
        guard typed.count > 1 || !isStillTyping else {
            words[index] = typed.first ?? ""
            return
        }
        guard !typed.isEmpty else {
            words[index] = ""
            return
        }
        let filled = Array(words.indices[index...].prefix(typed.count))
        for (field, word) in zip(filled, typed) {
            words[field] = word
        }
        let last = filled[filled.count - 1]
        // Several words that reach the last field are a whole phrase, and nothing is left to type.
        let open = isStillTyping && filled.count == typed.count && last < words.count - 1 ? last : nil
        for field in filled where field != open {
            words[field] = Self.written(out: words[field])
        }
        focus = open ?? next(after: last)
    }

    /// The field at `index` got the cursor, or the one that had it lost it.
    mutating func moveFocus(to index: Int?) {
        guard index != focus else { return }
        leaveFocusedField()
        focus = index
    }

    /// The return key. Behind the last field there is nowhere to go, so the keyboard closes.
    mutating func advance() {
        guard let focus else { return }
        moveFocus(to: next(after: focus))
    }

    /// The delete key in a field that is already empty.
    mutating func stepBack() {
        guard let focus, focus > 0 else { return }
        moveFocus(to: focus - 1)
    }

    /// Puts `word` in place of the one being typed and moves on.
    mutating func complete(with word: String) {
        guard let focus else { return }
        words[focus] = word
        advance()
    }

    // MARK: - What the fields show

    /// The words that begin the way the one being typed does. Empty once it can only be itself.
    var suggestions: [String] {
        guard let focus, !words[focus].isEmpty else { return [] }
        let matches = Self.words(beginningWith: words[focus])
        return matches.elementsEqual([words[focus]]) ? [] : Array(matches.prefix(3))
    }

    /// True for a field that was left with something in it that is no word of the list.
    func isMarked(_ index: Int) -> Bool {
        index != focus && !words[index].isEmpty && !Mnemonic.isWord(words[index])
    }

    /// What was typed, in the order of the fields. The field the user is still in counts as the word it can
    /// only become, like the fields that were left.
    var phrase: String {
        words.map(Self.written(out:)).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// How many of the fields hold a word of the list.
    var enteredCount: Int {
        words.map(Self.written(out:)).filter(Mnemonic.isWord).count
    }

    var isComplete: Bool {
        enteredCount == words.count
    }

    // MARK: -

    private func next(after index: Int) -> Int? {
        index + 1 < words.count ? index + 1 : nil
    }

    private mutating func leaveFocusedField() {
        guard let focus else { return }
        words[focus] = Self.written(out: words[focus])
    }

    /// A beginning that can only become one word, written out. In this list that is the case from the fourth
    /// letter at the latest. Anything else stays as it was typed.
    private static func written(out typed: String) -> String {
        guard !typed.isEmpty, !Mnemonic.isWord(typed) else { return typed }
        let matches = words(beginningWith: typed)
        return matches.count == 1 ? matches[matches.startIndex] : typed
    }

    /// The list is in alphabetical order, so the words with one beginning stand together. Looking through
    /// all of it for every field on every key would be felt while typing.
    private static func words(beginningWith typed: String) -> ArraySlice<String> {
        let list = Mnemonic.wordList
        var first = list.startIndex
        var end = list.endIndex
        while first < end {
            let middle = (first + end) / 2
            if list[middle] < typed {
                first = middle + 1
            } else {
                end = middle
            }
        }
        return list[first...].prefix { $0.hasPrefix(typed) }
    }
}
