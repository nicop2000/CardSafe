import Testing
@testable import CardSafe

@Suite("DigitField")
struct DigitFieldTests {
    /// A field as far as it decides what to do with a text handed to it.
    private final class Field {
        private var typed = TypedTexts()

        func types(_ texts: String...) {
            texts.forEach { typed.add($0) }
        }

        func takes(_ text: String) -> Bool {
            typed.isFromOutside(text)
        }
    }

    @Test("A text that comes back late is not taken for a new one")
    func lateText() {
        let field = Field()
        #expect(field.takes("4539"))
        field.types("453", "45", "4")
        #expect(!field.takes("4539"), "The text from before the first key")
        #expect(!field.takes("45"))
        #expect(!field.takes("4"))
        #expect(!field.takes("4"), "The same text is handed over whenever the form is drawn")
    }

    @Test("A text set elsewhere is taken, and what was typed before it is forgotten")
    func textFromOutside() {
        let field = Field()
        #expect(field.takes(""))
        field.types("4", "45")
        #expect(field.takes("3714 496353 98431"))
        #expect(field.takes("4"))
    }

    @Test("A text typed twice counts as the later one")
    func repeatedText() {
        let field = Field()
        #expect(field.takes(""))
        field.types("4", "", "4")
        #expect(!field.takes("4"))
        #expect(field.takes(""), "The empty text was typed before the 4 that has come back")
    }
}
