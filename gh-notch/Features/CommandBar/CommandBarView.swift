import AppKit
import SwiftUI

/// The AI command bar: a Spotlight-style text field rendered in the notch.
///
/// Parses locally first (math, percentages, counts, transforms, date) and shows
/// a live on-device result as you type; unrecognized queries dispatch to the
/// configured AI endpoint on submit. The result line shows underneath with a
/// badge marking on-device vs. remote and a copy button. A remote answer streams in
/// (see `StreamingAnswerView`) after a thinking state (border sweep plus a shimmering
/// label); Stop or Esc cancels it. Up and Down walk the command history. When empty, a
/// few example chips hint at what's possible. Local results are capped to two lines and
/// streamed answers scroll past a fixed height, so the panel can't balloon.
struct CommandBarView: View {
    @Bindable var viewModel: CommandBarViewModel
    @FocusState private var isFocused: Bool
    @State private var copied = false
    @State private var copyToken = 0

    /// Example commands shown when the field is empty.
    private let hints = ["12 * 8", "20% of 80", "upper hello"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            inputField

            if viewModel.isThinking {
                thinkingRow
            } else if let result = viewModel.result {
                if result.handledLocally {
                    resultRow(result)
                } else {
                    answerRow(result)
                }
            } else if showHints {
                hintRow
            }
        }
        .animation(NotchMotion.micro, value: viewModel.result == nil)
        .animation(NotchMotion.micro, value: viewModel.phase)
        .onAppear { isFocused = true }
        .onChange(of: viewModel.input) { _, _ in
            copied = false
            viewModel.previewLocal()
        }
    }

    private var inputField: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(NotchPalette.textSecondary)
                .layoutProbe("cmd.fieldIcon", kind: .symbol)

            TextField("Type a command…", text: $viewModel.input)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(NotchPalette.textPrimary)
                .focused($isFocused)
                .layoutProbe("cmd.fieldText", font: ProbeFont(size: 13, weight: .regular))
                .onSubmit { Task { await viewModel.submit() } }
                .onKeyPress(.upArrow) {
                    viewModel.handle(.up)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    viewModel.handle(.down)
                    return .handled
                }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: Self.fieldRadius, style: .continuous)
                .fill(NotchPalette.fillControl)
        )
        .layoutProbe("cmd.field", kind: .box)
        .overlay {
            if viewModel.isThinking { ThinkingBorder(cornerRadius: Self.fieldRadius).transition(.opacity) }
        }
    }

    private static let fieldRadius: CGFloat = 8

    private var showHints: Bool {
        isFocused && viewModel.input.isEmpty && !viewModel.isBusy
    }

    private var thinkingRow: some View {
        HStack(spacing: 6) {
            ThinkingLabel()
            Spacer(minLength: 6)
            stopButton
        }
        .layoutProbe("cmd.thinking", kind: .symbol)
        .transition(.opacity)
    }

    private func badge(for result: CommandResult) -> some View {
        Image(systemName: result.handledLocally ? "lock.fill" : "cloud")
            .font(.system(size: 9))
            .foregroundStyle(result.handledLocally ? .green : .orange)
            .layoutProbe("cmd.badge", kind: .symbol)
            .help(result.handledLocally ? "Resolved on-device" : "From your AI endpoint")
    }

    private func resultRow(_ result: CommandResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            badge(for: result)
            Text(result.output)
                .font(.system(size: 12))
                .foregroundStyle(NotchPalette.textPrimary)
                .lineLimit(2)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            copyButton
        }
        .layoutProbe("cmd.result", kind: .symbol)
        .transition(.opacity)
    }

    /// A remote answer: streams in, with Stop while it runs and Copy any time.
    private func answerRow(_ result: CommandResult) -> some View {
        HStack(alignment: .top, spacing: 6) {
            badge(for: result)
                .padding(.top, 3)
            StreamingAnswerView(
                rendered: viewModel.renderedAnswer,
                runs: viewModel.runs,
                chunkCount: viewModel.chunkCount
            )
            VStack(spacing: 6) {
                copyButton
                if viewModel.isStreaming { stopButton }
            }
            .layoutProbe("cmd.actions", kind: .symbol)
        }
        .transition(.opacity)
    }

    private var copyButton: some View {
        Button(action: copy) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11))
                .foregroundStyle(copied ? Color.green : NotchPalette.textSecondary)
        }
        .buttonStyle(.plain)
        .help("Copy result")
    }

    private var stopButton: some View {
        Button { viewModel.cancelStream() } label: {
            Image(systemName: "stop.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(NotchPalette.textSecondary)
        }
        .buttonStyle(.plain)
        .help("Stop (Esc)")
    }

    private var hintRow: some View {
        HStack(spacing: 6) {
            ForEach(hints, id: \.self) { hint in
                Button { viewModel.input = hint } label: {
                    Text(hint)
                        .font(.system(size: 11))
                        .foregroundStyle(NotchPalette.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(NotchPalette.fillSubtle))
                }
                .buttonStyle(.plain)
            }
        }
        .layoutProbe("cmd.hints", kind: .box)
        .transition(.opacity)
    }

    private func copy() {
        guard let output = viewModel.result?.output else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(output, forType: .string)
        copied = true
        copyToken &+= 1
        let token = copyToken
        DispatchQueue.main.asyncAfter(deadline: .now() + MotionClock.wall(1.2)) {
            if copyToken == token { copied = false }
        }
    }
}

#Preview {
    CommandBarView(viewModel: CommandBarViewModel())
        .frame(width: 340)
        .padding()
        .background(Color.black)
}
