import SwiftUI

@main
struct CardSafeWatchApp: App {
    @StateObject private var client: WatchClient

    init() {
        let phone = PhoneSessionLink()
        let client = WatchClient(keys: WatchKeyStore(), phone: phone)
        phone.answer = client.answer
        phone.onChange = { [weak client] in
            Task {
                await client?.refresh()
            }
        }
        _client = StateObject(wrappedValue: client)
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView(client: client)
                .tint(.accent)
        }
    }
}

extension Color {
    static let accent = Color(.displayP3, red: 1, green: 0.573, blue: 0.918)
}
