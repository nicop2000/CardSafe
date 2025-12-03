//
//  BackgroundGradient.swift
//  CardSafe
//
//  Created by Nico Petersen on 03.12.25.
//

import SwiftUI

struct BackgroundGradient: View {

    var radialGradient: RadialGradient {
        RadialGradient(
            colors: [Color.black.opacity(colorScheme == .dark ? 0.45 : 0.22), .clear],
            center: .center,
            startRadius: colorScheme == .dark ? 60 : 70,
            endRadius: colorScheme == .dark ? 560 : 520
        )
    }
    @Environment(\.colorScheme) var colorScheme
    var body: some View {
        ZStack {
            if colorScheme == .dark {
                Color.white.opacity(0.55)
                    .ignoresSafeArea()
            }
            // Adaptive vignette to preserve center contrast
            radialGradient
            .blendMode(.multiply)
            .ignoresSafeArea()
//
//
//            // Vibrant angular wash, stronger in light mode
            AngularGradient(
                gradient: Gradient(colors: [
                    Color.pink.opacity(colorScheme == .dark ? 0.55 : 0.65),
//                    Color.orange.opacity(colorScheme == .dark ? 0.55 : 0.65),
//                    Color.yellow.opacity(colorScheme == .dark ? 0.45 : 0.5),
//                    Color.mint.opacity(colorScheme == .dark ? 0.5 : 0.55),
//                    Color.cyan.opacity(colorScheme == .dark ? 0.55 : 0.65),
//                    Color.blue.opacity(colorScheme == .dark ? 0.55 : 0.65),
                    Color.indigo.opacity(colorScheme == .dark ? 0.55 : 0.65),
                    Color.purple.opacity(colorScheme == .dark ? 0.55 : 0.65),
                    Color.pink.opacity(colorScheme == .dark ? 0.55 : 0.65)
                ]),
                center: .center
            )
            .blendMode(.overlay)
            .blur(radius: colorScheme == .dark ? 28 : 36)
            .ignoresSafeArea()
//
//            // Color blobs for depth (brighter in light mode, subdued in dark)
            Circle()
                .fill(
                    LinearGradient(colors: [
                        Color.pink.opacity(colorScheme == .dark ? 0.35 : 0.6),
                        Color.orange.opacity(colorScheme == .dark ? 0.22 : 0.45)
                    ], startPoint: .top, endPoint: .bottom)
                )
                .frame(width: colorScheme == .dark ? 280 : 320, height: colorScheme == .dark ? 280 : 320)
                .blur(radius: colorScheme == .dark ? 90 : 80)
                .offset(x: -160, y: -210)
                .accessibilityHidden(true)
//
            Circle()
                .fill(
                    LinearGradient(colors: [
                        Color.cyan.opacity(colorScheme == .dark ? 0.3 : 0.55),
                        Color.blue.opacity(colorScheme == .dark ? 0.2 : 0.4)
                    ], startPoint: .leading, endPoint: .trailing)
                )
                .frame(width: colorScheme == .dark ? 360 : 400, height: colorScheme == .dark ? 360 : 400)
                .blur(radius: colorScheme == .dark ? 110 : 100)
                .offset(x: 190, y: 240)
                .accessibilityHidden(true)
//
//            // Subtle highlight band (stronger in light mode)
            LinearGradient(colors: [
                .clear,
                Color.white.opacity(colorScheme == .dark ? 0.08 : 0.16),
                .clear
            ], startPoint: .leading, endPoint: .trailing)
            .frame(height: 2)
            .rotationEffect(.degrees(14))
            .offset(y: -120)
            .blendMode(.screen)
            .opacity(colorScheme == .dark ? 0.6 : 0.9)
        }
        .opacity(colorScheme == .dark ? 0.70 : 0.45)
    }
}

#Preview {
    BackgroundGradient()
}
