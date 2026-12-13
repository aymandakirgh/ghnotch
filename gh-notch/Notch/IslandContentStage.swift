import SwiftUI

/// The staged look of island content as it arrives or leaves: it fades in, sharpens out of
/// a blur and widens from a narrowed horizontal scale, all on one animatable value so a
/// single spring drives the three together. Clipped by the island shape, the content is
/// revealed by the growing shell instead of popping.
struct IslandContentStage: ViewModifier, Animatable {
    var opacity: Double
    var blur: Double
    var scaleX: Double

    /// Content that is not there yet (insertion start, removal end).
    static let hidden = IslandContentStage(
        opacity: 0, blur: MotionTuning.contentBlur, scaleX: MotionTuning.contentScaleX
    )
    /// Content at rest.
    static let shown = IslandContentStage(opacity: 1, blur: 0, scaleX: 1)

    var animatableData: AnimatablePair<Double, AnimatablePair<Double, Double>> {
        get { AnimatablePair(opacity, AnimatablePair(blur, scaleX)) }
        set {
            opacity = newValue.first
            blur = newValue.second.first
            scaleX = newValue.second.second
        }
    }

    func body(content: Content) -> some View {
        #if DEBUG
        if MotionLog.isEnabled {
            MotionLog.sample("content", [opacity, blur, scaleX])
        }
        #endif
        return content
            .scaleEffect(x: max(0.001, scaleX), y: 1, anchor: .top)
            .blur(radius: max(0, blur))
            .opacity(min(1, max(0, opacity)))
    }

    /// Insertion: delayed contentIn spring so the shell leads. Removal: the reverse on the
    /// contentOut spring with no delay. Reduce Motion drops the blur and scale entirely.
    static func transition(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return .opacity.animation(NotchMotion.reducedMotion)
        }
        let stage = AnyTransition.modifier(active: hidden, identity: shown)
        return .asymmetric(
            insertion: stage.animation(NotchMotion.contentInAnimation(reduceMotion: false)),
            removal: stage.animation(NotchMotion.contentOutAnimation(reduceMotion: false))
        )
    }
}

/// Scales its content about the top centre, so a hovered island grows down and outward but
/// never leaves the screen top. A `GeometryEffect`, so the scale interpolates on the
/// spring that set it and every frame is observable for `MotionLog`.
struct IslandScaleEffect: GeometryEffect {
    var scale: CGFloat

    var animatableData: CGFloat {
        get { scale }
        set { scale = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        #if DEBUG
        if MotionLog.isEnabled {
            MotionLog.sample("scale", [Double(scale)])
        }
        #endif
        let anchorX = size.width / 2
        var transform = CGAffineTransform(translationX: anchorX, y: 0)
        transform = transform.scaledBy(x: scale, y: scale)
        transform = transform.translatedBy(x: -anchorX, y: 0)
        return ProjectionTransform(transform)
    }
}
