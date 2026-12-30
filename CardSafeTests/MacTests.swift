#if os(macOS)
import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import CardSafe

/// A window with SwiftUI content, as the app has one.
@MainActor
private func makeWindow(_ content: some View, size: CGSize = CGSize(width: 500, height: 400)) -> NSWindow {
    let window = NSWindow(contentRect: CGRect(origin: CGPoint(x: 100, y: 100), size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.contentView = NSHostingView(rootView: content)
    window.orderFront(nil)
    window.contentView?.layoutSubtreeIfNeeded()
    return window
}

@MainActor
private func fields(in window: NSWindow) -> [NSTextField] {
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    return all(window.contentView!).compactMap { $0 as? NSTextField }.filter(\.isEditable)
}

/// Lets SwiftUI and AppKit do what they have put off.
@MainActor
private func settle() async {
    try? await Task.sleep(for: .milliseconds(150))
}

@Suite("Lock window on the Mac", .serialized)
@MainActor
struct MacLockWindowTests {
    private final class Model: ObservableObject {
        @Published var isLocked = false
    }

    private struct Root: View {
        @ObservedObject var model: Model

        var body: some View {
            Text(verbatim: "entries")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { LockWindow(isLocked: model.isLocked) { Text(verbatim: "locked") } }
        }
    }

    @Test("The lock takes the window and its open sheet off the screen and gives both back as they were")
    func sheetSurvivesTheLock() async throws {
        let model = Model()
        let main = makeWindow(Root(model: model))
        defer { main.close() }
        let sheet = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        sheet.isReleasedWhenClosed = false
        let field = NSTextField(string: "half typed")
        sheet.contentView?.addSubview(field)
        main.beginSheet(sheet, completionHandler: nil)
        await settle()
        #expect(main.isVisible && sheet.isVisible)
        #expect(LockCover.window == nil)

        model.isLocked = true
        await settle()
        let cover = try #require(LockCover.window)
        #expect(cover.isVisible)
        #expect(cover.frame == main.frame)
        #expect(!main.isVisible)
        #expect(!sheet.isVisible)

        cover.setFrameOrigin(CGPoint(x: 180, y: 160))
        let moved = cover.frame
        model.isLocked = false
        await settle()
        #expect(LockCover.window == nil)
        #expect(!cover.isVisible)
        #expect(main.isVisible)
        #expect(main.frame == moved)
        #expect(sheet.isVisible)
        #expect(main.attachedSheet === sheet)
        #expect(field.stringValue == "half typed")
        main.endSheet(sheet)
    }

    @Test("A window that something brings up while locked is taken away again")
    func staysHidden() async throws {
        let model = Model()
        let main = makeWindow(Root(model: model))
        defer { main.close() }
        model.isLocked = true
        await settle()

        main.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: main)
        await settle()
        #expect(!main.isVisible)
        #expect(LockCover.window?.isVisible == true)

        model.isLocked = false
        await settle()
        #expect(main.isVisible)
    }
}

@Suite("Text fields on the Mac", .serialized)
@MainActor
struct MacFieldTests {
    private final class Model: ObservableObject {
        @Published var text = ""
    }

    private struct Digits: View {
        @ObservedObject var model: Model
        var body: some View { DigitField(text: $model.text, format: .cardNumber) }
    }

    private struct Unpastable: View {
        @ObservedObject var model: Model
        var body: some View { UnpastableField(text: $model.text) }
    }

    @Test("Digits are grouped while they are typed, faster than the view is drawn")
    func digits() async throws {
        let model = Model()
        let window = makeWindow(Digits(model: model))
        defer { window.close() }
        let field = try #require(fields(in: window).first)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        for digit in "4539148803436467" {
            editor.insertText(String(digit), replacementRange: editor.selectedRange())
        }
        #expect(field.stringValue == "4539 1488 0343 6467")
        await settle()
        #expect(field.stringValue == "4539 1488 0343 6467")
        #expect(model.text == "4539 1488 0343 6467")
    }

    @Test("The recovery check takes typed letters and nothing that is pasted")
    func unpastable() async throws {
        let model = Model()
        let window = makeWindow(Unpastable(model: model))
        defer { window.close() }
        let field = try #require(fields(in: window).first)
        window.makeFirstResponder(field)
        let editor = try #require(field.currentEditor() as? NSTextView)
        editor.insertText("abandon", replacementRange: editor.selectedRange())
        #expect(model.text == "abandon")

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.setString("zoo", forType: .string)
        #expect(editor.readablePasteboardTypes.isEmpty)
        #expect(!editor.readSelection(from: pasteboard))
        #expect(model.text == "abandon")
    }

    @Test("Space moves to the next word, the delete key in an empty field back, and a whole phrase is dealt out")
    func words() async throws {
        let secret = VaultSecret()
        var taken: String?
        let window = makeWindow(SecretEntryView(identifier: "test") { taken = $0; return nil }, size: CGSize(width: 500, height: 700))
        defer { window.close() }
        await settle()
        let words = fields(in: window).compactMap { $0 as? WordTextField }
        try #require(words.count == VaultSecret.wordCount)
        func type(_ text: String) {
            guard let editor = window.firstResponder as? NSTextView else { return }
            for letter in text { editor.insertText(String(letter), replacementRange: editor.selectedRange()) }
        }

        window.makeFirstResponder(words[0])
        type("abandon ability")
        #expect(words[0].stringValue == "abandon")
        #expect(words[1].stringValue == "ability")
        #expect(words[1].isFirstResponder)

        (window.firstResponder as? NSTextView)?.string = ""
        (window.firstResponder as? NSTextView)?.didChangeText()
        (window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        #expect(words[0].isFirstResponder)

        let editor = try #require(window.firstResponder as? NSTextView)
        editor.selectAll(nil)
        editor.insertText(secret.phrase, replacementRange: editor.selectedRange())
        await settle()
        #expect(words.map(\.stringValue) == secret.words.map { String($0) })
        #expect(taken == nil)
    }
}

@Suite("Clipboard and recovery sheet on the Mac", .serialized)
@MainActor
struct MacSheetTests {
    @Test("What was copied is cleared, unless something else was copied since")
    func clipboard() {
        let general = Clipboard.pasteboard
        let pasteboard = NSPasteboard.withUniqueName()
        Clipboard.pasteboard = pasteboard
        defer {
            Clipboard.pasteboard = general
            pasteboard.releaseGlobally()
        }
        Clipboard.copy("4242")
        #expect(pasteboard.string(forType: .string) == "4242")
        Clipboard.forgetCopied()
        #expect(pasteboard.string(forType: .string) == nil)

        Clipboard.copy("4242")
        pasteboard.clearContents()
        pasteboard.setString("mine", forType: .string)
        Clipboard.forgetCopied()
        #expect(pasteboard.string(forType: .string) == "mine")
    }

    @Test("The recovery sheet is one page with every word on it")
    func pdf() throws {
        let secret = VaultSecret()
        let document = try #require(PDFDocument(data: RecoverySheet.pdf(secret: secret, date: .now)))
        #expect(document.pageCount == 1)
        let text = try #require(document.string)
        for word in secret.words {
            #expect(text.contains(word))
        }
    }
}
#endif
