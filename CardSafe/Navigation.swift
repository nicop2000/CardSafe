import SwiftUI

final class NavigationModel: ObservableObject {
    @Published var path: NavigationPath = NavigationPath()
}
