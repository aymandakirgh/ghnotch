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
    private let scheduler: IdleScheduler
    private var last: NowPlayingSnapshot = .idle
    private var observing = false
    /// The island let go of a paused session; it comes back on resume or a new track.
    private var retractedForIdle = false
    private var pausedTimer: (() -> Void)?

    /// Runs `action` after `delay` seconds and returns a handle that cancels it. Injected so
    /// tests control time; the default sleeps on the main actor.
    typealias IdleScheduler = @MainActor (TimeInterval, @escaping @MainActor () -> Void) -> () -> Void

    static let sleepingScheduler: IdleScheduler = { delay, action in
        let task = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            action()
        }
        return { task.cancel() }
    }

    init(
        store: NowPlayingStore,
        scheduler: IdleScheduler? = nil,
        viewModels: @escaping () -> [NotchViewModel]
    ) {
        self.store = store
        self.scheduler = scheduler ?? Self.sleepingScheduler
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
        pausedTimer?()
        pausedTimer = nil
    }

    /// Bring panels that were rebuilt (a display change) back in line with the current
    /// music state, without a peek.
    func resync() {
        guard last.phase != .none, !retractedForIdle else { return }
        for viewModel in viewModels() { apply(.activate, to: viewModel) }
    }

    /// Compare the store with the last snapshot and apply what changed.
    func sync() {
        let next = NowPlayingSnapshot(store.state)
        let old = last
        let effects = retractedForIdle
            ? NowPlayingActivityLogic.effectsAfterIdleRetract(from: old, to: next)
            : NowPlayingActivityLogic.effects(from: old, to: next)
        last = next
        if effects.contains(.activate) || next.phase == .none { retractedForIdle = false }
        updatePausedTimer(from: old, to: next)
        for effect in effects {
            for viewModel in viewModels() { apply(effect, to: viewModel) }
        }
    }

    private func updatePausedTimer(from old: NowPlayingSnapshot, to new: NowPlayingSnapshot) {
        switch NowPlayingActivityLogic.pausedTimer(from: old, to: new) {
        case .keep:
            return
        case .cancel:
            pausedTimer?()
            pausedTimer = nil
        case .start:
            pausedTimer?()
            guard !retractedForIdle else { pausedTimer = nil; return }
            pausedTimer = scheduler(NowPlayingActivityLogic.pausedRetractDelay) { [weak self] in
                self?.retractPausedSession()
            }
        }
    }

    private func retractPausedSession() {
        pausedTimer = nil
        guard last.phase == .paused, !retractedForIdle else { return }
        retractedForIdle = true
        for viewModel in viewModels() { apply(.deactivate, to: viewModel) }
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
            // An answer in flight keeps the island; music returns when it is done.
            if !viewModel.aiActive { viewModel.handle(.activityPosted(.nowPlaying)) }
        case .peek(let identity):
            guard !viewModel.aiActive else { return }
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
