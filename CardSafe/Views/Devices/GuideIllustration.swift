import SwiftUI

enum GuideScene {
    case syncSwitch
    case sameAccount
    case password
    case secret
}

/// A small drawing of what a step of the guide is about.
struct GuideIllustration: View {
    let scene: GuideScene
    /// The drawn switch mirrors the real one where the step offers it.
    var isSwitchOn = true

    var body: some View {
        content
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity)
            .frame(height: 92)
            .background(.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .dynamicTypeSize(.large)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var content: some View {
        switch scene {
            case .syncSwitch:
                HStack(spacing: 14) {
                    Image(systemName: "arrow.triangle.2.circlepath.icloud.fill")
                        .font(.system(size: 34))
                    Capsule()
                        .fill(isSwitchOn ? AnyShapeStyle(.green) : AnyShapeStyle(Color(.systemGray3)))
                        .frame(width: 58, height: 32)
                        .overlay(alignment: isSwitchOn ? .trailing : .leading) {
                            Circle().fill(.white).padding(3)
                        }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
            case .sameAccount:
                HStack(spacing: 12) {
                    Image(systemName: "iphone")
                        .font(.system(size: 46))
                    link
                    Image(systemName: "person.icloud.fill")
                        .font(.system(size: 38))
                    link
                    Image(systemName: "ipad")
                        .font(.system(size: 50))
                }
            case .password:
                HStack(spacing: 14) {
                    Image(systemName: "iphone")
                        .font(.system(size: 50))
                    HStack(spacing: 7) {
                        ForEach(0..<6, id: \.self) { _ in
                            Circle().frame(width: 8, height: 8)
                        }
                        Image(systemName: "lock.open.fill")
                            .font(.system(size: 20))
                            .padding(.leading, 6)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                }
            case .secret:
                HStack(spacing: 12) {
                    Image(systemName: "qrcode")
                        .font(.system(size: 44))
                    link
                    Image(systemName: "qrcode.viewfinder")
                        .font(.system(size: 30))
                        .padding(10)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    link
                    Image(systemName: "iphone")
                        .font(.system(size: 50))
                }
        }
    }

    private var link: some View {
        HStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { _ in
                Circle().frame(width: 4, height: 4)
            }
        }
        .opacity(0.6)
    }
}
