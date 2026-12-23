import SwiftUI
import UIKit

extension Notification.Name {
    static let nasPlayOpenQuickSwitch = Notification.Name("nasPlayOpenQuickSwitch")
}

struct RightEdgeSwipeBackModifier: ViewModifier {
    let isEnabled: Bool
    let idleHint: String
    let releaseHint: String
    let onCommit: () -> Void

    @State private var dragX: CGFloat = 0
    @State private var didTriggerThresholdHaptic = false

    private var dismissProgress: Double {
        min(1.0, max(0.0, Double(-dragX) / 140.0))
    }

    private var isCommitted: Bool {
        dragX <= -72
    }

    func body(content: Content) -> some View {
        GeometryReader { geo in
            ZStack {
                content
                    .scaleEffect(dragX < 0 ? (1.0 - CGFloat(dismissProgress) * 0.065) : 1.0)
                    .offset(x: dragX * 0.40)
                    .clipShape(RoundedRectangle(cornerRadius: dragX < 0 ? CGFloat(dismissProgress) * 26 : 0, style: .continuous))

                if dragX < -10 {
                    HStack {
                        Spacer()
                        Label(isCommitted ? releaseHint : idleHint, systemImage: "chevron.left.circle.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.72), in: Capsule())
                            .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.7))
                            .shadow(color: .black.opacity(0.35), radius: 8)
                            .padding(.trailing, 14)
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .simultaneousGesture(
                DragGesture(minimumDistance: 16)
                    .onChanged { value in
                        guard isEnabled,
                              value.startLocation.x >= max(0, geo.size.width - 42),
                              value.translation.width < 0,
                              abs(value.translation.width) > abs(value.translation.height) * 1.25 else {
                            return
                        }
                        dragX = min(0, value.translation.width)
                        if isCommitted && !didTriggerThresholdHaptic {
                            didTriggerThresholdHaptic = true
                            UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.85)
                        } else if !isCommitted {
                            didTriggerThresholdHaptic = false
                        }
                    }
                    .onEnded { value in
                        guard dragX < 0 else { return }
                        didTriggerThresholdHaptic = false
                        let predictedX = value.predictedEndTranslation.width
                        if value.translation.width <= -72 || predictedX <= -220 {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.75)
                            dragX = 0
                            onCommit()
                        } else {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                                dragX = 0
                            }
                        }
                    }
            )
        }
        .ignoresSafeArea()
    }
}

extension View {
    func rightEdgeSwipeBack(
        isEnabled: Bool = true,
        idleHint: String = "左滑返回",
        releaseHint: String = "松手返回",
        onCommit: @escaping () -> Void
    ) -> some View {
        modifier(
            RightEdgeSwipeBackModifier(
                isEnabled: isEnabled,
                idleHint: idleHint,
                releaseHint: releaseHint,
                onCommit: onCommit
            )
        )
    }
}
