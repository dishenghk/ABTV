import AVFoundation
import SwiftUI
import UIKit

@MainActor
class VideoPictureView: UIView {
    let video = AVPlayerLayer()
    private let backdrop = UIImageView()
    private var sizeObservation: NSKeyValueObservation?
    private var imageTask: Task<Void, Never>?
    private var backdropURL: URL?
    private var requestedURL: URL?
    private var landscapeGravity = AVLayerVideoGravity.resizeAspect

    override init(frame: CGRect) {
        super.init(frame: frame)
        backdrop.contentMode = .scaleToFill
        backdrop.backgroundColor = .black
        addSubview(backdrop)
        layer.addSublayer(video)
    }

    required init?(coder: NSCoder) { nil }

    func attachPicture(_ player: AVPlayer, backdropURL: URL?, landscapeGravity: AVLayerVideoGravity) {
        guard video.player !== player || self.backdropURL != backdropURL || self.landscapeGravity != landscapeGravity else { return }
        self.backdropURL = backdropURL
        self.landscapeGravity = landscapeGravity
        video.attachVideo(player)
        sizeObservation = player.currentItem?.observe(\.presentationSize, options: [.new]) { [weak self] _, _ in
            Task { @MainActor in self?.setNeedsLayout() }
        }
        setNeedsLayout()
    }

    func detachPicture() {
        sizeObservation = nil
        video.player = nil
        backdropURL = nil
        loadBackdrop(nil)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = video.player?.currentItem?.presentationSize ?? .zero
        let portrait = size.width > 0 && size.height > size.width
        let frame = portrait ? AVMakeRect(aspectRatio: size, insideRect: bounds) : bounds
        backdrop.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        video.videoGravity = portrait ? .resizeAspect : landscapeGravity
        video.bounds = CGRect(origin: .zero, size: frame.size)
        video.position = CGPoint(x: frame.midX, y: frame.midY)
        CATransaction.commit()
        loadBackdrop(portrait ? backdropURL : nil)
    }

    private func loadBackdrop(_ url: URL?) {
        guard requestedURL != url else { return }
        imageTask?.cancel()
        requestedURL = url
        backdrop.image = nil
        guard let url else { return }
        imageTask = Task { [weak self] in
            var request = URLRequest(url: url)
            request.httpShouldHandleCookies = false
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  !Task.isCancelled, self?.requestedURL == url else { return }
            self?.backdrop.image = UIImage(data: data)
        }
    }
}

extension View {
    func onPlaybackDirectionButtons(enabled: Bool = true, perform action: @escaping (Int) -> Void) -> some View {
        background {
            if enabled {
                PlaybackDirectionButtons(action: action)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct PlaybackDirectionButtons: UIViewRepresentable {
    let action: (Int) -> Void

    func makeUIView(context: Context) -> Anchor { Anchor() }
    func updateUIView(_ view: Anchor, context: Context) { view.action = action }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.detach() }

    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var action: ((Int) -> Void)?
        private lazy var up = recognizer(for: .upArrow)
        private lazy var down = recognizer(for: .downArrow)

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(up)
            window?.addGestureRecognizer(down)
        }

        func detach() {
            up.view?.removeGestureRecognizer(up)
            down.view?.removeGestureRecognizer(down)
        }

        private func recognizer(for press: UIPress.PressType) -> UITapGestureRecognizer {
            let gesture = UITapGestureRecognizer(target: self, action: #selector(pressed(_:)))
            gesture.allowedPressTypes = [NSNumber(value: press.rawValue)]
            gesture.allowedTouchTypes = []
            gesture.delegate = self
            return gesture
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.delegate !== self
        }

        @objc private func pressed(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .recognized else { return }
            action?(gesture === down ? 1 : -1)
        }
    }
}
