import AppKit
import SwiftUI

/// What a probe's rectangle stands for, so `tools/layout-check.py` knows how to measure it.
enum ProbeKind: String {
    /// A text line: measured by the ink inside its rectangle, baselines from `ProbeFont`.
    case text
    /// A glyph or composite of glyphs: measured by ink.
    case symbol
    /// A field, drop zone, tile or divider: measured by its rectangle.
    case box
    /// A scroll window: measured by ink, and checked for rows cut at its edges.
    case window
}

/// The vertical metrics of the font a probed `Text` is drawn in. The checker derives
/// baselines from them (`minY + ascender`, `maxY - descent`), so they are sampled from the
/// same `NSFont` the view asks for and never typed in twice.
struct ProbeFont {
    let size: CGFloat
    let weight: Font.Weight
    var rounded = false

    var nsFont: NSFont {
        let base = NSFont.systemFont(ofSize: size, weight: Self.nsWeight(weight))
        guard rounded, let descriptor = base.fontDescriptor.withDesign(.rounded) else { return base }
        return NSFont(descriptor: descriptor, size: size) ?? base
    }

    private static func nsWeight(_ weight: Font.Weight) -> NSFont.Weight {
        switch weight {
        case .semibold: return .semibold
        case .medium: return .medium
        case .bold: return .bold
        default: return .regular
        }
    }
}

#if DEBUG
/// DEBUG-only registry of where each probed view sits (points, top-left origin of the panel).
/// `SnapshotRecorder` writes it into the `.json` sidecar of every snapshot. The registry is
/// guarded by a lock so a geometry callback never races the recorder.
final class LayoutProbe: @unchecked Sendable {
    static let shared = LayoutProbe()

    struct Entry {
        var rect: CGRect
        var kind: ProbeKind
        var font: ProbeFont?
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var baselines: [String: (first: CGFloat, last: CGFloat)] = [:]

    func set(_ id: String, _ entry: Entry) {
        lock.lock()
        entries[id] = entry
        lock.unlock()
    }

    /// Offsets of the first and last text baseline from the top of the probed view, as SwiftUI
    /// laid the text out (font metrics only approximate them). Kept apart from the rect because
    /// layout reports them before the geometry callback runs.
    func setBaselines(_ id: String, first: CGFloat, last: CGFloat) {
        lock.lock()
        baselines[id] = (first, last)
        lock.unlock()
    }

    func remove(_ id: String) {
        lock.lock()
        entries[id] = nil
        baselines[id] = nil
        lock.unlock()
    }

    /// The registry as JSON-ready values.
    func export() -> [String: [String: Any]] {
        lock.lock()
        defer { lock.unlock() }
        return Dictionary(uniqueKeysWithValues: entries.map { id, entry in
            var item: [String: Any] = [
                "rect": [entry.rect.minX, entry.rect.minY, entry.rect.width, entry.rect.height].map(Double.init),
                "kind": entry.kind.rawValue
            ]
            if let font = entry.font?.nsFont {
                item["ascender"] = Double(font.ascender)
                item["descent"] = Double(-font.descender)
                item["capHeight"] = Double(font.capHeight)
            }
            if let baselines = self.baselines[id] {
                item["baselineFirst"] = Double(baselines.first)
                item["baselineLast"] = Double(baselines.last)
            }
            return (id, item)
        })
    }
}

private struct LayoutProbeModifier: ViewModifier {
    let id: String
    let kind: ProbeKind
    let font: ProbeFont?

    func body(content: Content) -> some View {
        probed(content)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                LayoutProbe.shared.set(id, .init(rect: frame, kind: kind, font: font))
            }
            .onDisappear { LayoutProbe.shared.remove(id) }
    }

    @ViewBuilder
    private func probed(_ content: Content) -> some View {
        if font != nil { BaselineReader(id: id) { content } } else { content }
    }
}

/// Reads the first and last text baseline of its one subview while SwiftUI lays it out and
/// hands them to the registry, then passes both through unchanged. Only probes that carry a
/// font (text) pay for it.
private struct BaselineReader: Layout {
    let id: String

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        subview.place(at: bounds.origin, anchor: .topLeading, proposal: ProposedViewSize(bounds.size))
        let dims = subview.dimensions(in: ProposedViewSize(bounds.size))
        LayoutProbe.shared.setBaselines(id, first: dims[.firstTextBaseline], last: dims[.lastTextBaseline])
    }

    func explicitAlignment(
        of guide: VerticalAlignment, in bounds: CGRect, proposal: ProposedViewSize,
        subviews: Subviews, cache: inout ()
    ) -> CGFloat? {
        guard let subview = subviews.first, guide == .firstTextBaseline || guide == .lastTextBaseline else {
            return nil
        }
        return subview.dimensions(in: proposal)[guide]
    }
}
#endif

extension View {
    /// Reports this view's frame to the layout gate (DEBUG only; returns `self` in release).
    /// Attach it directly to the view whose edges are measured, inside any trim or padding
    /// that is not part of the element.
    @ViewBuilder
    func layoutProbe(_ id: String, kind: ProbeKind = .text, font: ProbeFont? = nil) -> some View {
        #if DEBUG
        modifier(LayoutProbeModifier(id: id, kind: kind, font: font))
        #else
        self
        #endif
    }
}

extension View {
    /// The same probe for a text drawn in a `NotchType` role: the role supplies the metrics.
    func layoutProbe(_ id: String, role: NotchType.Role, kind: ProbeKind = .text) -> some View {
        layoutProbe(id, kind: kind, font: role.probeFont)
    }
}
