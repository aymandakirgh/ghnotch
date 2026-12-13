import Foundation
import Observation

/// Turns the store's state into notch events: music widens the island into a resting
/// activity, a track change plays a peek over it, and a stop retracts it. The decisions
/// live in `NowPlayingActivityLogic`; this class only observes the store and applies the
/// effects to every panel's view model.
@MainActor
final class NowPlayingActivityCoordinator {

    private let store: NowPlayingStore
    private let viewModels: () -> [NotchViewModel]
    private var last: NowPlayingSnapshot = .idle
    private var observing = false

    init(store: NowPlayingStore, viewModels: @escaping () -> [NotchViewModel]) {
        self.store = store
        self.viewModels = viewModels
    }

    /// Begin following the store. Safe to call twice.
    func start() {
        guard !observing else { return }
        observing = true
        sync()
        track()
    }

    func stop() {
        observing = false
    }

    /// Bring panels that were rebuilt (a display change) back in line with the current
    /// music state, without a peek.
    func resync() {
        guard last.phase != .none else { return }
        for viewModel in viewModels() { apply(.activate, to: viewModel) }
    }

    /// Compare the store with the last snapshot and apply what changed.
    func sync() {
        let next = NowPlayingSnapshot(store.state)
        let effects = NowPlayingActivityLogic.effects(from: last, to: next)
        last = next
        for effect in effects {
            for viewModel in viewModels() { apply(effect, to: viewModel) }
        }
    }

    private func track() {
        guard observing else { return }
        withObservationTracking {
            _ = store.state
        } onChange: { [weak self] in
            // onChange runs before the new value lands; read it on the next main turn.
            Task { @MainActor [weak self] in
                guard let self, observing else { return }
                sync()
                track()
            }
        }
    }

    private func apply(_ effect: NowPlayingEffect, to viewModel: NotchViewModel) {
        switch effect {
        case .activate:
            viewModel.setRestingActivity(.nowPlaying)
            viewModel.handle(.activityPosted(.nowPlaying))
        case .peek(let identity):
            viewModel.handle(.peekPosted(.nowPlaying(trackIdentity: identity)))
        case .deactivate:
            viewModel.setRestingActivity(nil)
            viewModel.handle(.activityDismissed(.nowPlaying))
            // A track-change peek must not outlive the music it announced.
            if case .peek(let content) = viewModel.state, content.isNowPlaying {
                viewModel.handle(.timeout(.peek))
            }
        }
    }
}
