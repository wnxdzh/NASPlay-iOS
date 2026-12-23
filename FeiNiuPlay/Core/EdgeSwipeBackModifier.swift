import SwiftUI
import UIKit

extension Notification.Name {
    static let nasPlayOpenQuickSwitch = Notification.Name("nasPlayOpenQuickSwitch")
}

struct RightEdgeSwipeBackModifier: ViewModifier {
    let isEnabled: Bool
    let idleHint: String
    let releaseHint: String
    let enableLongHoldQuickSwitch: Bool
    let onCommit: () -> Void

    @State private var dragX: CGFloat = 0
    @State private var didTriggerThresholdHaptic = false
    @State private var isLongHoldSwitchArmed = false
    @State private var holdTask: Task<Void, Never>?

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
                        Label(
                            isLongHoldSwitchArmed ? "松手切换来源" : (isCommitted ? releaseHint : idleHint),
                            systemImage: isLongHoldSwitchArmed ? "square.grid.2x2.fill" : "chevron.left.circle.fill"
                        )
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(
                            (isLongHoldSwitchArmed ? Color.blue.opacity(0.88) : Color.black.opacity(0.72)),
                            in: Capsule()
                        )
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
                            startLongHoldTimerIfNeeded()
                        } else if !isCommitted {
                            didTriggerThresholdHaptic = false
                            cancelLongHoldTimer()
                        }
                    }
                    .onEnded { value in
                        guard dragX < 0 else { return }
                        let triggerSwitch = isLongHoldSwitchArmed
                        cancelLongHoldTimer()
                        didTriggerThresholdHaptic = false
                        let predictedX = value.predictedEndTranslation.width
                        if triggerSwitch {
                            UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: 0.85)
                            dragX = 0
                            onCommit()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                                NotificationCenter.default.post(name: .nasPlayOpenQuickSwitch, object: nil)
                            }
                        } else if value.translation.width <= -72 || predictedX <= -220 {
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

    private func startLongHoldTimerIfNeeded() {
        guard enableLongHoldQuickSwitch, holdTask == nil else { return }
        holdTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled, isCommitted else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                isLongHoldSwitchArmed = true
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.9)
        }
    }

    private func cancelLongHoldTimer() {
        holdTask?.cancel()
        holdTask = nil
        if isLongHoldSwitchArmed {
            isLongHoldSwitchArmed = false
        }
    }
}

extension View {
    func rightEdgeSwipeBack(
        isEnabled: Bool = true,
        idleHint: String = "左滑返回",
        releaseHint: String = "松手返回",
        enableLongHoldQuickSwitch: Bool = true,
        onCommit: @escaping () -> Void
    ) -> some View {
        modifier(
            RightEdgeSwipeBackModifier(
                isEnabled: isEnabled,
                idleHint: idleHint,
                releaseHint: releaseHint,
                enableLongHoldQuickSwitch: enableLongHoldQuickSwitch,
                onCommit: onCommit
            )
        )
    }
}
