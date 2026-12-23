import AVFoundation
import SwiftUI
import UIKit

final class PlayerLayerContainerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    private var readyObservation: NSKeyValueObservation?
    var onReadyChange: ((Bool) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isUserInteractionEnabled = false
        readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            DispatchQueue.main.async {
                self?.onReadyChange?(ready)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        readyObservation?.invalidate()
    }
}

struct NativePlayerLayerView: UIViewRepresentable {
    let player: AVPlayer?
    let shouldFill: Bool
    @Binding var isReadyForDisplay: Bool

    func makeUIView(context: Context) -> PlayerLayerContainerView {
        let view = PlayerLayerContainerView()
        view.playerLayer.videoGravity = shouldFill ? .resizeAspectFill : .resizeAspect
        view.onReadyChange = { ready in
            if isReadyForDisplay != ready {
                isReadyForDisplay = ready
            }
        }
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerLayerContainerView, context: Context) {
        let gravity: AVLayerVideoGravity = shouldFill ? .resizeAspectFill : .resizeAspect
        if uiView.playerLayer.videoGravity != gravity {
            uiView.playerLayer.videoGravity = gravity
        }
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
            let ready = uiView.playerLayer.isReadyForDisplay && player != nil
            if isReadyForDisplay != ready {
                DispatchQueue.main.async {
                    self.isReadyForDisplay = ready
                }
            }
        }
    }
}
