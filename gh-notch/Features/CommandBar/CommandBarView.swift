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
        VStack(alignment: .leading, spacing: NotchSpacing.s) {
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
        HStack(spacing: NotchSpacing.inline) {
            Image(systemName: "sparkle.magnifyingglass")
                .font(.system(size: NotchType.Symbol.regular))
                .foregroundStyle(NotchPalette.textSecondary)
                .frame(width: NotchSpacing.iconColumn)
                .layoutProbe("cmd.fieldIcon", kind: .symbol)

            TextField("Type a command…", text: $viewModel.input)
                .textFieldStyle(.plain)
                .notchType(.body)
                .foregroundStyle(NotchPalette.textPrimary)
                .focused($isFocused)
                .layoutProbe("cmd.fieldText", role: .body)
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
        .padding(.horizontal, NotchSpacing.controlH)
        .padding(.vertical, NotchSpacing.controlV)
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
    /// Hit frame of the Copy and Stop buttons.
    private static let actionHit: CGFloat = 20

    private var showHints: Bool {
        isFocused && viewModel.input.isEmpty && !viewModel.isBusy
    }

    private var thinkingRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.inline) {
            ThinkingLabel()
                .textBoxTrim(.callout, bottom: true)
            Spacer(minLength: NotchSpacing.inline)
            stopButton
        }
        .padding(.leading, NotchSpacing.controlH)
        .layoutProbe("cmd.thinking", role: .callout)
        .transition(.opacity)
    }

    private func badge(for result: CommandResult) -> some View {
        Image(systemName: result.handledLocally ? "lock.fill" : "cloud")
            .font(.system(size: NotchType.Symbol.small))
            .foregroundStyle(result.handledLocally ? .green : .orange)
            .frame(width: NotchSpacing.iconColumn)
            .layoutProbe("cmd.badge", kind: .symbol)
            .centredOnCaps(.callout)
            .help(result.handledLocally ? "Resolved on-device" : "From your AI endpoint")
    }

    private func resultRow(_ result: CommandResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.inline) {
            badge(for: result)
            Text(result.output)
                .notchType(.callout)
                .foregroundStyle(NotchPalette.textPrimary)
                .lineLimit(2)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .textBoxTrim(.callout, bottom: true)
            Spacer(minLength: NotchSpacing.inline)
            copyButton
        }
        .padding(.leading, NotchSpacing.controlH)
        .layoutProbe("cmd.result", role: .callout)
        .transition(.opacity)
    }

    /// A remote answer: the badge sits on the field icon's column and the text on the field
    /// text's, the first line shares a baseline with both, and Copy and Stop are one pair at
    /// the trailing edge (Stop left of Copy, so Copy never moves when Stop leaves).
    private func answerRow(_ result: CommandResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: NotchSpacing.inline) {
            badge(for: result)
            StreamingAnswerView(
                rendered: viewModel.renderedAnswer,
                runs: viewModel.runs,
                chunkCount: viewModel.chunkCount
            )
            HStack(spacing: NotchSpacing.xs) {
                if viewModel.isStreaming { stopButton }
                copyButton
            }
            .layoutProbe("cmd.actions", kind: .symbol)
        }
        .padding(.leading, NotchSpacing.controlH)
        // The answer scrolls, so it has no baseline to read: trim by the font's descent.
        .padding(.bottom, -AIAnswerText.role.descent)
        .transition(.opacity)
    }

    private var copyButton: some View {
        Button(action: copy) {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: NotchType.Symbol.small))
                .foregroundStyle(copied ? Color.green : NotchPalette.textSecondary)
                .frame(width: Self.actionHit, height: Self.actionHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The hit frame is 20 pt, the layout box only 4: a button must not set the row's height.
        .padding(.vertical, -NotchSpacing.s)
        .centredOnCaps(.callout)
        .help("Copy result")
    }

    private var stopButton: some View {
        Button { viewModel.cancelStream() } label: {
            Image(systemName: "stop.circle.fill")
                .font(.system(size: NotchType.Symbol.small))
                .foregroundStyle(NotchPalette.textSecondary)
                .frame(width: Self.actionHit, height: Self.actionHit)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The hit frame is 20 pt, the layout box only 4: a button must not set the row's height.
        .padding(.vertical, -NotchSpacing.s)
        .centredOnCaps(.callout)
        .help("Stop (Esc)")
    }

    private var hintRow: some View {
        HStack(spacing: NotchSpacing.inline) {
            ForEach(hints, id: \.self) { hint in
                Button { viewModel.input = hint } label: {
                    Text(hint)
                        .notchType(.caption)
                        .foregroundStyle(NotchPalette.textSecondary)
                        .padding(.horizontal, NotchSpacing.s)
                        .padding(.vertical, NotchSpacing.xs)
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
