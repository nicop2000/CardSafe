#if os(macOS)
import AppKit
import PDFKit

@MainActor
enum Clipboard {
    /// The pasteboard's count when the app last wrote to it. A higher one means that something else was copied since.
    private static var copied: Int?
    /// A test takes one of its own, to leave alone what the user has copied.
    static var pasteboard = NSPasteboard.general

    /// Stays on this Mac, is marked for clipboard managers to leave alone, and is cleared after a minute
    /// or when the app quits.
    static func copy(_ text: String) {
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        pasteboard.setString(text, forType: .string)
        pasteboard.setString("", forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        let count = pasteboard.changeCount
        copied = count
        Task {
            try? await Task.sleep(for: .seconds(60))
            if copied == count {
                forgetCopied()
            }
        }
    }

    static func forgetCopied() {
        if let copied, pasteboard.changeCount == copied {
            pasteboard.clearContents()
        }
        copied = nil
    }
}

@MainActor
enum PasswordQuestion {
    /// Attached to the window or sheet the question comes from, so that a lock takes it out of sight as well.
    static func ask(message: String) async -> String? {
        guard var window = NSApp.keyWindow ?? NSApp.mainWindow else {
            print("No window to ask for the password in")
            return nil
        }
        while let sheet = window.attachedSheet {
            window = sheet
        }
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = String(localized: "Passwort")
        field.contentType = .password
        field.setAccessibilityIdentifier("confirm.password")
        let alert = NSAlert()
        alert.messageText = String(localized: "Passwort eingeben")
        alert.informativeText = message
        alert.accessoryView = field
        alert.addButton(withTitle: String(localized: "OK"))
        alert.addButton(withTitle: String(localized: "Abbrechen"))
        alert.window.initialFirstResponder = field
        let answer = await alert.beginSheetModal(for: window)
        return answer == .alertFirstButtonReturn ? field.stringValue : nil
    }
}

@MainActor
enum SheetPrinter {
    /// The print panel, which also saves as a PDF.
    static func print(_ pdf: Data) {
        guard let window = NSApp.keyWindow,
              let operation = PDFDocument(data: pdf)?.printOperation(for: .shared, scalingMode: .pageScaleToFit, autoRotate: false) else {
            return
        }
        operation.jobTitle = String(localized: "Hidden Pocket Wiederherstellungsbogen")
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
}
#endif
