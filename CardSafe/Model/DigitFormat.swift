import Foundation

/// How a field for digits writes what is typed into it.
enum DigitFormat {
    case cardNumber
    case cvv

    struct Edit: Equatable {
        let text: String
        /// Where the insertion point belongs, as a UTF-16 offset into `text`.
        let caret: Int
    }

    var prompt: String {
        switch self {
        case .cardNumber: String(localized: "1234 5678 9012 3456")
        case .cvv: ""
        }
    }

    func format(_ input: String) -> String {
        switch self {
        case .cardNumber: PaymentInfo.formattedCardNumber(input)
        case .cvv: String(input.filter(\.isWholeNumber).prefix(4))
        }
    }

    /// The same for a field that tells of an edit only once it is made: `typed` is what `text` has become,
    /// with the insertion point at `caret`.
    func following(_ text: String, typed: String, caret: Int) -> Edit {
        let old = Array(text.utf16), new = Array(typed.utf16)
        let end = max(0, old.count - (new.count - caret))
        let start = zip(old.prefix(end), new.prefix(caret)).prefix { $0 == $1 }.count
        let inserted = (typed as NSString).substring(with: NSRange(location: start, length: caret - start))
        return replacing(NSRange(location: start, length: end - start), of: text, with: inserted)
    }

    /// Replaces a part of `text` and keeps the insertion point behind the digit it was behind.
    func replacing(_ range: NSRange, of text: String, with replacement: String) -> Edit {
        let text = text as NSString
        let beforeCaret = text.substring(to: range.location) + replacement
        let formatted = format(beforeCaret + text.substring(from: range.location + range.length))

        var digitsBeforeCaret = beforeCaret.filter(\.isWholeNumber).count
        var caret = formatted.startIndex
        while digitsBeforeCaret > 0, caret < formatted.endIndex {
            if formatted[caret].isWholeNumber {
                digitsBeforeCaret -= 1
            }
            caret = formatted.index(after: caret)
        }
        return Edit(text: formatted, caret: caret.utf16Offset(in: formatted))
    }
}
