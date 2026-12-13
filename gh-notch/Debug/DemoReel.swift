#if DEBUG
import AppKit

/// DEBUG-only `--demo-reel`: one curated script of about 22 s that shows the product at its best, on
/// the real state machine and motion engine. Only the data sources are fakes: a fake streaming
/// dispatcher and a scripted now-playing source. With `--record <dir>` every frame is rendered by
/// `ReelRecorder`; without it the reel just plays, for watching it on a screen.
///
/// Timeline (seconds from the first frame):
/// collapsed 0, hover peek 1.5, expand 2.8, type 3.7, submit 4.6 (thinking sweep, then the answer
/// streams in from 5.8), pointer leaves 7.4 (the island collapses to the orb), answer-ready peek
/// 9.4, music starts 11.6 (activity widens), track-change peek 13.2, expand over music 16.8,
/// collapse 19.6, end 21.8.
@MainActor
final class DemoReel {

    static var isRequested: Bool { CommandLine.arguments.contains("--demo-reel") }

    /// A little faster than the full AI demo, so the whole answer lands inside the reel.
    static let chunkInterval: TimeInterval = 0.06

    private let viewModel: NotchViewModel
    private let nowPlaying: DemoNowPlayingSource
    private let commandBar: CommandBarViewModel?
    private let recorder: ReelRecorder?
    private var task: Task<Void, Never>?

    init(
        viewModel: NotchViewModel,
        nowPlaying: DemoNowPlayingSource,
        commandBar: CommandBarViewModel?,
        panel: @escaping () -> NSWindow?
    ) {
        self.viewModel = viewModel
        self.nowPlaying = nowPlaying
        self.commandBar = commandBar
        recorder = ReelRecorder.requestedDirectory.map { directory in
            ReelRecorder(directory: directory, panel: panel, notch: { [weak viewModel] in
                ReelRecorder.NotchMetrics(
                    width: viewModel?.collapsedNotchWidth ?? NotchGeometry.fallbackWidth,
                    height: viewModel?.collapsedNotchHeight ?? NotchGeometry.fallbackHeight,
                    side: viewModel?.sideWidth ?? 0)
            })
        }
    }

    func start() {
        task = Task { [weak self] in
            await self?.play()
            NSApp.terminate(nil)
        }
    }

    private func wait(_ seconds: TimeInterval) async {
        await MotionClock.sleep(seconds)
    }

    private func step(_ name: String) {
        MotionLog.event(name)
        recorder?.event(name)
    }

    private func play() async {
        guard let bar = commandBar else { return }
        // Let the panel position itself and the first layout pass finish before frame one.
        await wait(1.0)
        MotionLog.event("demo_start")
        recorder?.start()

        await playAssistant(bar)
    }

    /// The first half: collapsed, hover peek, expand, type and submit, the orb, the answer peek.
    private func playAssistant(_ bar: CommandBarViewModel) async {
        await wait(1.5) // collapsed: time and battery flank the notch
        step("reel_hover_peek")
        viewModel.handle(.peekPosted(PeekContent(id: "demo")))
        viewModel.setPointerInside(true)
        await wait(1.3)

        step("reel_expand")
        viewModel.setPointerInside(true)
        viewModel.handle(.tap)
        await wait(0.9)

        step("reel_type")
        for character in DemoAI.prompt {
            bar.input.append(character)
            await wait(0.035)
        }
        await wait(0.1)
        step("reel_submit")
        Task { await bar.submit() }
        await wait(1.2) // the thinking sweep
        await wait(1.1) // the answer materialising
        recorder?.mark("ai_bar")
        await wait(0.7)

        step("reel_pointer_leaves")
        viewModel.setPointerInside(false)
        viewModel.handle(.escape)
        await wait(2.0) // the orb, until the answer is ready and its peek appears
        recorder?.mark("ai_peek")
        await wait(2.2)
        step("reel_peek_end")
        viewModel.handle(.timeout(.peek))
        // Clear the answer, so the panel opened over the music later starts from the Now Playing card.
        bar.reset()
        await wait(0.2)

        await playMusic()
    }

    /// The second half: music starts, the track changes, the panel opens over it and closes.
    private func playMusic() async {
        step("reel_music")
        nowPlaying.emit(DemoNowPlayingSource.first)
        await wait(1.6)
        recorder?.mark("activity")

        step("reel_track_change")
        nowPlaying.emit(DemoNowPlayingSource.second)
        await wait(1.8)
        recorder?.mark("peek")
        await wait(NowPlayingActivityLogic.peekDuration - 1.8)
        step("reel_peek_end")
        viewModel.handle(.timeout(.peek))
        await wait(0.6)

        step("reel_expand_music")
        viewModel.setPointerInside(true)
        viewModel.handle(.tap)
        await wait(2.0)
        recorder?.mark("hero")
        await wait(0.8)

        step("reel_collapse")
        viewModel.setPointerInside(false)
        viewModel.handle(.escape)
        await wait(2.2)
        MotionLog.event("demo_end")
        recorder?.finish()
    }
}
#endif
