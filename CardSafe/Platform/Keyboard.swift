import SwiftUI

enum Keyboard {
    /// Takes the cursor out of whatever field has it.
    @MainActor
    static func dismiss() {
        #if os(macOS)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #else
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #endif
    }
}

#if os(iOS)
typealias WordTextField = UITextField

extension UITextField {
    func takeKeyboard() {
        becomeFirstResponder()
        // The page follows a tap into a field by itself, but not a cursor that is handed on.
        var above = superview
        while let view = above, !(view is UIScrollView) {
            above = view.superview
        }
        guard let page = above as? UIScrollView else { return }
        page.scrollRectToVisible(convert(bounds, to: page).insetBy(dx: 0, dy: -24), animated: true)
    }

    func giveUpKeyboard() {
        resignFirstResponder()
    }
}
#endif
