import SwiftUI

#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

// What the two platforms call by different names, or what only one of them has.

extension Color {
    #if os(macOS)
    static let pageBackground = Color(nsColor: .windowBackgroundColor)
    static let raisedBackground = Color(nsColor: .controlBackgroundColor)
    static let hairline = Color(nsColor: .separatorColor)
    static let faintLabel = Color(nsColor: .tertiaryLabelColor)
    static let fieldFill = Color(nsColor: .tertiarySystemFill)
    static let drawnSwitchOff = Color(nsColor: .systemGray)
    #else
    static let pageBackground = Color(uiColor: .systemGroupedBackground)
    static let raisedBackground = Color(uiColor: .secondarySystemGroupedBackground)
    static let hairline = Color(uiColor: .separator)
    static let faintLabel = Color(uiColor: .tertiaryLabel)
    static let fieldFill = Color(uiColor: .tertiarySystemFill)
    static let drawnSwitchOff = Color(uiColor: .systemGray3)
    #endif

    static func adaptive(light: PlatformColor, dark: PlatformColor) -> Color {
        #if os(macOS)
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
        #else
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
        #endif
    }
}

extension Bundle {
    /// On the Mac the title names the window, so it tells the development app from the App Store app.
    static var appTitle: Text {
        #if os(macOS)
        Text(verbatim: main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Hidden Pocket")
        #else
        Text("Hidden Pocket")
        #endif
    }
}

extension ToolbarItemPlacement {
    #if os(macOS)
    static let listLock = ToolbarItemPlacement.automatic
    static let listAdd = ToolbarItemPlacement.primaryAction
    static let trailingClose = ToolbarItemPlacement.cancellationAction
    #else
    static let listLock = ToolbarItemPlacement.topBarLeading
    static let listAdd = ToolbarItemPlacement.bottomBar
    static let trailingClose = ToolbarItemPlacement.topBarTrailing
    #endif
}

extension View {
    func inlineNavigationTitle() -> some View {
        #if os(macOS)
        self
        #else
        navigationBarTitleDisplayMode(.inline)
        #endif
    }

    /// A button with a word in the toolbar of the Mac ends right at the first and the last letter.
    func toolbarTextPadding() -> some View {
        #if os(macOS)
        padding(.horizontal, 8)
        #else
        self
        #endif
    }

    func capitalizesWords() -> some View {
        #if os(macOS)
        self
        #else
        textInputAutocapitalization(.words)
        #endif
    }

    func neverCapitalizes() -> some View {
        #if os(macOS)
        self
        #else
        textInputAutocapitalization(.never)
        #endif
    }

    func digitKeyboard() -> some View {
        #if os(macOS)
        self
        #else
        keyboardType(.numberPad)
        #endif
    }

    /// A sheet on the Mac is as large as its content asks for, and a page that scrolls asks for nothing.
    func sheetSize() -> some View {
        #if os(macOS)
        frame(minWidth: 460, idealWidth: 540, minHeight: 520, idealHeight: 680)
        #else
        self
        #endif
    }
}

/// Sections in the look of the system's settings. On the Mac only a form has it.
struct GroupedList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        #if os(macOS)
        Form { content }
            .formStyle(.grouped)
        #else
        List { content }
        #endif
    }
}
