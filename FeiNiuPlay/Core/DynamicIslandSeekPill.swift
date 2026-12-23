import SwiftUI
import UIKit

/// Seek HUD Pill positioned cleanly BELOW the Dynamic Island / top safe area cutout
/// so the hardware pill or status bar never obscures fast-forward info.
struct DynamicIslandSeekPill: View {
    let title: String
    let subtitle: String
    let progressRatio: Double
    let fallbackTopSafeArea: CGFloat

    static func topOffset(for safeAreaTop: CGFloat) -> CGFloat {
        if safeAreaTop >= 54 {
            return safeAreaTop + 10
        }
        return max(16, safeAreaTop + 8)
    }

    private var effectiveTopSafeArea: CGFloat {
        let winTop = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first(where: \.isKeyWindow)?
            .safeAreaInsets.top ?? 0
        return max(fallbackTopSafeArea, winTop)
    }

    private var isBackwardSeek: Bool {
        title.contains("-")
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                Image(systemName: isBackwardSeek ? "backward.fill" : "forward.fill")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.accentColor)
                Text(title)
                    .font(.system(size: 14.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.86))
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.18))
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(4, geo.size.width * CGFloat(progressRatio)))
                }
            }
            .frame(height: 3)
        }
        .frame(maxWidth: 276)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.90))
                .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.6))
                .shadow(color: .black.opacity(0.5), radius: 14, y: 5)
        )
        .padding(.top, Self.topOffset(for: effectiveTopSafeArea))
        .allowsHitTesting(false)
    }
}
