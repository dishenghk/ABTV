import SwiftUI

enum RemoteHoldPhase { case began, ended, cancelled }

@MainActor @Observable
final class TripleConnect {
    private enum Motion {
        case forward, reverse(from: Double)
    }
    private var motion: Motion?
    private var started = ContinuousClock.now
    var progress: Double? {
        guard let motion else { return nil }
        let elapsed = (ContinuousClock.now - started) / animationDuration
        switch motion {
        case .forward: return min(1, elapsed)
        case .reverse(let from): return max(0, from - elapsed)
        }
    }
    private(set) var message: String?
    private var task: Task<Void, Never>?
    private var held = false
    private var sending = false
    private var animationDuration: Duration = .seconds(3)

    func handlePress(_ phase: RemoteHoldPhase, aid: Int64, auth: AuthStore, login: @escaping () -> Void) {
        switch phase {
        case .ended: release(); return
        case .cancelled: cancelPress(); return
        case .began: break
        }
        let account = auth.mid
        let signedIn = auth.isLoggedIn
        begin {
            guard auth.mid == account, auth.isLoggedIn == signedIn else { return nil }
            guard auth.isLoggedIn else {
                login()
                return "登录后才能一键三连哦"
            }
            do {
                return try await BiliArchiveLike.triple(aid: aid, auth: auth)?.message
            } catch BiliAPIError.apiError(let code, let message) {
                return "三连未完成，\(message)（\(code)）"
            }
        }
    }

    func begin(duration: Duration = .seconds(3), submit: @escaping @MainActor () async throws -> String?) {
        guard !held, !sending else { return }
        if case .forward = motion { return }
        task?.cancel()
        held = true
        message = nil
        animationDuration = duration
        started = .now
        motion = .forward
        let deadline = started + duration
        task = Task {
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            motion = nil
            sending = true
            do {
                let result = try await submit()
                if !Task.isCancelled { message = result }
            } catch {
                if !Task.isCancelled { message = error.localizedDescription }
            }
            guard !Task.isCancelled else { return }
            sending = false
            guard message != nil else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { message = nil }
        }
    }

    func release() {
        guard held else { return }
        held = false
        guard !sending, let value = progress, value < 1 else { return }
        task?.cancel()
        started = .now
        motion = .reverse(from: value)
        let deadline = started + animationDuration * value
        task = Task {
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            if !Task.isCancelled { motion = nil }
        }
    }

    func cancelPress() {
        held = false
        guard motion != nil else { return }
        task?.cancel()
        motion = nil
    }

    func reset() {
        task?.cancel()
        held = false
        sending = false
        motion = nil
        message = nil
    }
}

/// Install only while the owning control has focus. A supplied tap action owns the physical press.
struct RemoteButtonHold: UIViewRepresentable {
    static let recognitionDelay: TimeInterval = 0.5
    var pressType: UIPress.PressType = .select
    var tap: (() -> Void)? = nil
    var swipeDirection: UISwipeGestureRecognizer.Direction? = nil
    let action: (RemoteHoldPhase) -> Void

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.pressType = pressType
        anchor.tap = tap
        anchor.swipeDirection = swipeDirection
        return anchor
    }
    func updateUIView(_ view: Anchor, context: Context) {
        view.action = action
        view.tap = tap
    }
    static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.detach() }

    final class Anchor: UIView, UIGestureRecognizerDelegate {
        var action: ((RemoteHoldPhase) -> Void)?
        var tap: (() -> Void)?
        var swipeDirection: UISwipeGestureRecognizer.Direction?
        var pressType: UIPress.PressType = .select
        private var holding = false
        private lazy var gesture: UILongPressGestureRecognizer = {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(changed))
            gesture.allowedPressTypes = [NSNumber(value: pressType.rawValue)]
            gesture.allowedTouchTypes = []
            gesture.minimumPressDuration = RemoteButtonHold.recognitionDelay
            gesture.delaysTouchesBegan = tap != nil
            gesture.delegate = self
            return gesture
        }()
        private lazy var tapGesture: UITapGestureRecognizer = {
            let tapGesture = UITapGestureRecognizer(target: self, action: #selector(tapped))
            tapGesture.allowedPressTypes = [NSNumber(value: pressType.rawValue)]
            tapGesture.allowedTouchTypes = []
            tapGesture.delaysTouchesBegan = true
            tapGesture.delegate = self
            tapGesture.require(toFail: gesture)
            return tapGesture
        }()
        private lazy var swipeGesture: UISwipeGestureRecognizer? = {
            guard let swipeDirection else { return nil }
            let swipeGesture = UISwipeGestureRecognizer(target: self, action: #selector(swiped))
            swipeGesture.direction = swipeDirection
            swipeGesture.allowedPressTypes = []
            swipeGesture.allowedTouchTypes = [UITouch.TouchType.indirect.rawValue as NSNumber]
            swipeGesture.delegate = self
            return swipeGesture
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            window?.addGestureRecognizer(gesture)
            if tap != nil { window?.addGestureRecognizer(tapGesture) }
            if let swipeGesture { window?.addGestureRecognizer(swipeGesture) }
        }

        func detach() {
            gesture.view?.removeGestureRecognizer(gesture)
            if tap != nil { tapGesture.view?.removeGestureRecognizer(tapGesture) }
            if let swipeGesture { swipeGesture.view?.removeGestureRecognizer(swipeGesture) }
            end(cancelled: true)
        }

        private func end(cancelled: Bool) {
            guard holding else { return }
            holding = false
            action?(cancelled ? .cancelled : .ended)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.delegate !== self
        }

        @objc private func tapped() {
            if tapGesture.state == .recognized { tap?() }
        }

        @objc private func swiped(_ recognizer: UISwipeGestureRecognizer) {
            if recognizer.state == .recognized { tap?() }
        }

        @objc private func changed() {
            switch gesture.state {
            case .began: holding = true; action?(.began)
            case .ended: end(cancelled: false)
            case .cancelled, .failed: end(cancelled: true)
            default: break
            }
        }
    }
}

struct TripleConnectFeedback: View {
    let interaction: TripleConnect
    private let accent = Color(red: 1, green: 97 / 255, blue: 134 / 255)
    private let badges = [
        ("hand.thumbsup.fill", "点赞"),
        ("centsign.circle.fill", "投币"),
        ("star.fill", "收藏")
    ]

    var body: some View {
        if interaction.progress != nil {
            TimelineView(.animation(minimumInterval: 1 / 60)) { _ in
                let value = max(0, min(1, interaction.progress ?? 0))
                VStack(spacing: 18) {
                    HStack(spacing: 36) {
                        ForEach(badges.indices, id: \.self) { index in
                            ZStack {
                                Circle()
                                    .stroke(Color.white.opacity(0.22), lineWidth: 6)
                                Circle()
                                    .trim(from: 0, to: value)
                                    .stroke(accent, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                Image(systemName: badges[index].0)
                                    .font(.system(size: 32, weight: .bold))
                                    .foregroundStyle(value > 0.85 ? accent : .white)
                                    .scaleEffect(1 + 0.14 * value)
                            }
                            .frame(width: 82, height: 82)
                        }
                    }
                    Text("长按一键三连")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.horizontal, 44)
                .padding(.vertical, 28)
                .background(.black.opacity(0.82), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(accent.opacity(0.45 + 0.55 * value), lineWidth: 2)
                }
            }
            .accessibilityLabel("一键三连")
            .accessibilityIdentifier("player.triple.hold")
            .padding(.bottom, 60)
        } else if let message = interaction.message {
            Text(message).font(.system(size: 28)).foregroundStyle(.white)
                .padding().background(.black.opacity(0.8), in: .capsule)
                .padding(.bottom, 60)
        }
    }
}
