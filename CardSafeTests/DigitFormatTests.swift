import Foundation
import Testing
@testable import CardSafe

@Suite("DigitFormat")
struct DigitFormatTests {
    /// `|` marks the insertion point, `[...]` a selection.
    private func edit(_ marked: String, _ replacement: String, format: DigitFormat = .cardNumber) -> String {
        let start = marked.firstIndex { $0 == "|" || $0 == "[" }!
        let location = marked.distance(from: marked.startIndex, to: start)
        let length = marked.firstIndex(of: "]").map { marked.distance(from: start, to: $0) - 1 } ?? 0
        let text = marked.filter { !"|[]".contains($0) }
        let edit = format.replacing(NSRange(location: location, length: length), of: text, with: replacement)
        var result = edit.text
        result.insert("|", at: result.index(result.startIndex, offsetBy: edit.caret))
        return result
    }

    @Test("Typing digit by digit keeps their order", arguments: [
        ("4539148803436467", "4539 1488 0343 6467|"),
        ("371449635398431", "3714 496353 98431|"),
    ])
    func typing(number: String, expected: String) {
        let typed = number.reduce("|") { edit($0, String($1)) }
        #expect(typed == expected)
    }

    @Test("Edits keep the insertion point behind the same digit", arguments: [
        ("4242 |4242", "9", "4242 9|424 2"),
        ("4242| 4242", "9", "4242 9|424 2"),
        ("4242 4[2]42", "", "4242 4|42"),
        ("4242[ ]4242", "", "4242| 4242"),
        ("4242 [4]", "", "4242|"),
        ("[4242 4242]", "", "|"),
    ])
    func editing(before: String, replacement: String, expected: String) {
        #expect(edit(before, replacement) == expected)
    }

    @Test("A field that tells of an edit afterwards gets the same text and insertion point", arguments: [
        ("4242|", "42429|", "4242 9|"),
        ("4242 |4242", "4242 9|4242", "4242 9|424 2"),
        ("4242 42|42", "4242 4|42", "4242 4|42"),
        ("4242 4242|", "|", "|"),
        ("|", "4539148803436467|", "4539 1488 0343 6467|"),
        ("4444|", "4444|", "4444|"),
    ])
    func following(before: String, typed: String, expected: String) {
        func split(_ marked: String) -> (text: String, caret: Int) {
            let parts = marked.split(separator: "|", omittingEmptySubsequences: false)
            return (parts.joined(), parts[0].utf16.count)
        }
        let after = split(typed)
        let edit = DigitFormat.cardNumber.following(split(before).text, typed: after.text, caret: after.caret)
        let wanted = split(expected)
        #expect(edit == DigitFormat.Edit(text: wanted.text, caret: wanted.caret))
    }

    @Test("A pasted number is cleaned up and grouped", arguments: [
        ("|", "4539 1488 0343 6467", "4539 1488 0343 6467|"),
        ("|", " 3714-4963-5398-431\n", "3714 496353 98431|"),
        ("[4242 4242]", "4539 1488", "4539 1488|"),
        ("|", "abc", "|"),
    ])
    func pasting(before: String, pasted: String, expected: String) {
        #expect(edit(before, pasted) == expected)
    }

    @Test("Digits beyond the maximum are ignored")
    func maximum() {
        #expect(edit("6304 0000 0000 0000 000|", "9") == "6304 0000 0000 0000 000|")
        #expect(edit("1234|", "5", format: .cvv) == "1234|")
        #expect(edit("12|", "a", format: .cvv) == "12|")
    }
}
