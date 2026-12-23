import SwiftUI
import UIKit

enum TriPickGestureZone {
    /// Determines whether the UIKit video stage gesture overlay should claim a touch.
    /// Returning `false` yields hits directly to SwiftUI buttons/menus/scrubbers (including translucent right actions).
    static func shouldClaimOverlayTouch(at location: CGPoint, in size: CGSize, isOverlayVisible: Bool) -> Bool {
        guard size.width > 0, size.height > 0 else { return false }

        // Always yield right action rail (收藏 / 声音 / 存NAS / 更多) directly to SwiftUI
        if location.x >= max(0, size.width - 96) {
            return false
        }

        if isOverlayVisible {
            // Yield top navigation bar & bottom scrub/quick-seek area
            if location.y < 120 || location.y > max(120, size.height - 235) {
                return false
            }
            // Yield centered Play/Pause circular button
            let dx = location.x - size.width * 0.5
            let dy = location.y - size.height * 0.5
            if (dx * dx + dy * dy) <= (46 * 46) {
                return false
            }
        }

        return true
    }

    static func shouldAllowSingleTap(at location: CGPoint, in size: CGSize, isOverlayVisible: Bool) -> Bool {
        guard shouldClaimOverlayTouch(at: location, in: size, isOverlayVisible: isOverlayVisible) else {
            return false
        }
        let rightExclusionX = max(0, size.width - 96)

        if !isOverlayVisible {
            let minX = size.width * 0.16
            let maxX = min(size.width * 0.78, rightExclusionX)
            let minY = size.height * 0.16
            let maxY = size.height * 0.82
            return location.x >= minX && location.x <= maxX && location.y >= minY && location.y <= maxY
        }

        return location.y >= 120 && location.y <= max(120, size.height - 235)
    }

    static func shouldExcludeRightRailInteraction(at location: CGPoint, in size: CGSize) -> Bool {
        guard size.width > 0 else { return false }
        return location.x >= max(0, size.width - 96)
    }

    static func shouldBeginRightEdgeExit(
        startLocation: CGPoint,
        velocity: CGPoint,
        in size: CGSize
    ) -> Bool {
        guard size.width > 0 else { return false }
        let edgeStartThreshold = max(0, size.width - 44)
        return startLocation.x >= edgeStartThreshold &&
            velocity.x < -12 &&
            abs(velocity.x) > abs(velocity.y) * 1.15
    }

    static func shouldCommitRightEdgeExit(translationX: CGFloat, velocityX: CGFloat) -> Bool {
        translationX <= -75 || velocityX <= -360
    }
}

final class TriPickPassthroughTouchView: UIView {
    var shouldClaimTouch: ((CGPoint, CGSize) -> Bool)?

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard bounds.contains(point) else { return false }
        return shouldClaimTouch?(point, bounds.size) ?? true
    }
}

struct TriPickStageGestureOverlay: UIViewRepresentable {
    let isActive: Bool
    let canScrub: Bool
    let isOverlayVisible: Bool
    let onSingleTap: () -> Void
    let onDoubleTap: (CGPoint, CGSize) -> Void
    let onScrubBegin: () -> Void
    let onScrubChanged: (CGFloat, CGFloat) -> Void
    let onScrubEnded: (CGFloat, CGFloat) -> Void
    let onLongPressChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(
            isOverlayVisible: isOverlayVisible,
            onSingleTap: onSingleTap,
            onDoubleTap: onDoubleTap,
            onScrubBegin: onScrubBegin,
            onScrubChanged: onScrubChanged,
            onScrubEnded: onScrubEnded,
            onLongPressChanged: onLongPressChanged
        )
    }

    func makeUIView(context: Context) -> TriPickPassthroughTouchView {
        let view = TriPickPassthroughTouchView()
        view.backgroundColor = .clear
        let coordinator = context.coordinator
        view.shouldClaimTouch = { [weak coordinator] point, size in
            guard let coordinator else { return false }
            return TriPickGestureZone.shouldClaimOverlayTouch(
                at: point,
                in: size,
                isOverlayVisible: coordinator.isOverlayVisible
            )
        }

        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = coordinator
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)
        coordinator.panRecognizer = pan

        let doubleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        doubleTap.delegate = coordinator
        view.addGestureRecognizer(doubleTap)
        coordinator.doubleTapRecognizer = doubleTap

        let singleTap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleSingleTap(_:)))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        singleTap.require(toFail: pan)
        singleTap.delegate = coordinator
        view.addGestureRecognizer(singleTap)
        coordinator.singleTapRecognizer = singleTap

        let longPress = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38
        longPress.delegate = coordinator
        singleTap.require(toFail: longPress)
        view.addGestureRecognizer(longPress)
        coordinator.longPressRecognizer = longPress

        return view
    }

    func updateUIView(_ uiView: TriPickPassthroughTouchView, context: Context) {
        context.coordinator.isOverlayVisible = isOverlayVisible
        context.coordinator.onSingleTap = onSingleTap
        context.coordinator.onDoubleTap = onDoubleTap
        context.coordinator.onScrubBegin = onScrubBegin
        context.coordinator.onScrubChanged = onScrubChanged
        context.coordinator.onScrubEnded = onScrubEnded
        context.coordinator.onLongPressChanged = onLongPressChanged

        context.coordinator.panRecognizer?.isEnabled = isActive && canScrub
        context.coordinator.doubleTapRecognizer?.isEnabled = isActive
        context.coordinator.singleTapRecognizer?.isEnabled = isActive
        context.coordinator.longPressRecognizer?.isEnabled = isActive
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isOverlayVisible: Bool
        var onSingleTap: () -> Void
        var onDoubleTap: (CGPoint, CGSize) -> Void
        var onScrubBegin: () -> Void
        var onScrubChanged: (CGFloat, CGFloat) -> Void
        var onScrubEnded: (CGFloat, CGFloat) -> Void
        var onLongPressChanged: (Bool) -> Void

        weak var panRecognizer: UIPanGestureRecognizer?
        weak var doubleTapRecognizer: UITapGestureRecognizer?
        weak var singleTapRecognizer: UITapGestureRecognizer?
        weak var longPressRecognizer: UILongPressGestureRecognizer?

        init(
            isOverlayVisible: Bool,
            onSingleTap: @escaping () -> Void,
            onDoubleTap: @escaping (CGPoint, CGSize) -> Void,
            onScrubBegin: @escaping () -> Void,
            onScrubChanged: @escaping (CGFloat, CGFloat) -> Void,
            onScrubEnded: @escaping (CGFloat, CGFloat) -> Void,
            onLongPressChanged: @escaping (Bool) -> Void
        ) {
            self.isOverlayVisible = isOverlayVisible
            self.onSingleTap = onSingleTap
            self.onDoubleTap = onDoubleTap
            self.onScrubBegin = onScrubBegin
            self.onScrubChanged = onScrubChanged
            self.onScrubEnded = onScrubEnded
            self.onLongPressChanged = onLongPressChanged
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let view = gestureRecognizer.view else { return true }
            let loc = gestureRecognizer.location(in: view)

            if gestureRecognizer === panRecognizer, let pan = panRecognizer {
                let trans = pan.translation(in: view)
                let startX = loc.x - trans.x
                if startX < 28 || startX >= max(0, view.bounds.width - 96) {
                    return false
                }
                let vel = pan.velocity(in: view)
                return abs(vel.x) > abs(vel.y) * 1.25 && abs(vel.x) > 15
            }

            if gestureRecognizer === singleTapRecognizer {
                return TriPickGestureZone.shouldAllowSingleTap(
                    at: loc,
                    in: view.bounds.size,
                    isOverlayVisible: isOverlayVisible
                )
            }
            if gestureRecognizer === doubleTapRecognizer || gestureRecognizer === longPressRecognizer {
                return !TriPickGestureZone.shouldExcludeRightRailInteraction(at: loc, in: view.bounds.size)
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            false
        }

        @objc func handleSingleTap(_ tap: UITapGestureRecognizer) {
            guard tap.state == .ended else { return }
            onSingleTap()
        }

        @objc func handleDoubleTap(_ tap: UITapGestureRecognizer) {
            guard tap.state == .ended, let view = tap.view else { return }
            onDoubleTap(tap.location(in: view), view.bounds.size)
        }

        @objc func handlePan(_ pan: UIPanGestureRecognizer) {
            guard let view = pan.view else { return }
            let dx = pan.translation(in: view).x
            let width = max(280, view.bounds.width)
            switch pan.state {
            case .began:
                onScrubBegin()
            case .changed:
                onScrubChanged(dx, width)
            case .ended, .cancelled, .failed:
                onScrubEnded(dx, width)
            default:
                break
            }
        }

        @objc func handleLongPress(_ lp: UILongPressGestureRecognizer) {
            switch lp.state {
            case .began:
                onLongPressChanged(true)
            case .ended, .cancelled, .failed:
                onLongPressChanged(false)
            default:
                break
            }
        }
    }
}
