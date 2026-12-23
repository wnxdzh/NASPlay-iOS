import CoreGraphics
import Foundation

enum LongPressSpeedOption: Float, CaseIterable, Identifiable {
    case x2 = 2.0
    case x3 = 3.0
    case x4 = 4.0

    var id: Float { rawValue }

    var label: String {
        "\(Int(rawValue))×"
    }
}

enum VideoScrubMath {
    static let longPressSpeedStorageKey = "feiniu_long_press_speed"

    static var savedLongPressRate: Float {
        let val = UserDefaults.standard.float(forKey: longPressSpeedStorageKey)
        if val >= 2.0 { return val }
        return 2.0
    }

    static func saveLongPressRate(_ rate: Float) {
        UserDefaults.standard.set(rate, forKey: longPressSpeedStorageKey)
    }

    /// One-handed responsive horizontal scrub curve:
    /// - Gentle near 0 for accurate fine-tuning
    /// - Accelerates smoothly past ~35pt so a single comfortable thumb sweep reaches ~50%+ of the video
    static func targetSeconds(
        baseSeconds: Double,
        duration: Double,
        dx: CGFloat,
        containerWidth: CGFloat
    ) -> Double {
        guard duration > 0 else { return 0 }
        let safeW = Double(max(240, containerWidth))
        let u = Double(dx) / safeW
        let absU = abs(u)
        let sign = u >= 0 ? 1.0 : -1.0
        let ratioDelta = sign * (absU * 0.95 + pow(absU, 1.35) * 0.70)
        return min(duration, max(0, baseSeconds + duration * ratioDelta))
    }
}
