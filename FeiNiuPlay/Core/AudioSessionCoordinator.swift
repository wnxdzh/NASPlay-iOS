import AVFoundation
import UIKit

@MainActor
final class AudioSessionCoordinator {
    static let shared = AudioSessionCoordinator()

    var onInterruptionEndedShouldResume: (() -> Void)?
    var onRouteOldDeviceUnavailable: (() -> Void)?

    private var isConfigured = false

    private init() {}

    func configureIfNeeded() {
        guard !isConfigured else {
            ensureActive()
            return
        }
        isConfigured = true
        applyPlaybackCategory()
        registerNotifications()
    }

    func ensureActive() {
        applyPlaybackCategory()
    }

    private func applyPlaybackCategory() {
        let session = AVAudioSession.sharedInstance()
        do {
            if session.category != .playback || session.mode != .moviePlayback {
                try session.setCategory(.playback, mode: .moviePlayback, options: [])
            }
            try session.setActive(true, options: [])
        } catch {
            try? session.setCategory(.playback)
            try? session.setActive(true)
        }
    }

    private func registerNotifications() {
        let nc = NotificationCenter.default

        nc.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let userInfo = note.userInfo,
                  let typeRaw = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeRaw) else {
                return
            }
            if type == .ended {
                let optionsRaw = (userInfo[AVAudioSessionInterruptionOptionKey] as? UInt) ?? 0
                let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
                Task { @MainActor in
                    self?.ensureActive()
                    if options.contains(.shouldResume) {
                        self?.onInterruptionEndedShouldResume?()
                    }
                }
            }
        }

        nc.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard let userInfo = note.userInfo,
                  let reasonRaw = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonRaw) else {
                return
            }
            if reason == .oldDeviceUnavailable {
                Task { @MainActor in
                    self?.onRouteOldDeviceUnavailable?()
                }
            }
        }

        nc.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.ensureActive()
            }
        }
    }
}
