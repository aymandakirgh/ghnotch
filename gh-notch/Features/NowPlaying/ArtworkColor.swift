import CoreImage
import Foundation
import ImageIO

/// A colour as plain sRGB components in `0...1`, so the math stays testable without AppKit.
struct ArtworkRGB: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    static let white = ArtworkRGB(red: 1, green: 1, blue: 1)

    init(red: Double, green: Double, blue: Double) {
        self.red = Self.clamp(red)
        self.green = Self.clamp(green)
        self.blue = Self.clamp(blue)
    }

    private static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0
    }

    /// WCAG relative luminance.
    var luminance: Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG contrast ratio against pure black.
    var contrastOnBlack: Double {
        (luminance + 0.05) / 0.05
    }
}

/// Derives the one accent colour the island tints its bars and glow with.
enum ArtworkColor {

    /// Minimum contrast against black the accent is lifted to (WCAG AA for graphics is 3,
    /// body text 4.5; bars on a black island sit between, and 4.5 keeps them lively).
    static let minimumContrast: Double = 4.5

    /// Longest side of the downsampled copy the average is taken from.
    static let sampleSize = 32

    private static let context = CIContext(options: [.useSoftwareRenderer: true])

    /// Average colour of the image, via `CIAreaAverage` on a downsampled copy. `nil` for
    /// undecodable data or a fully transparent image.
    static func average(of data: Data) -> ArtworkRGB? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: sampleSize
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return average(of: thumbnail)
    }

    static func average(of image: CGImage) -> ArtworkRGB? {
        let input = CIImage(cgImage: image)
        guard
            let filter = CIFilter(name: "CIAreaAverage", parameters: [
                kCIInputImageKey: input,
                kCIInputExtentKey: CIVector(cgRect: input.extent)
            ]),
            let output = filter.outputImage,
            let space = CGColorSpace(name: CGColorSpace.sRGB)
        else { return nil }
        var pixel = [UInt8](repeating: 0, count: 4)
        context.render(
            output,
            toBitmap: &pixel,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: space
        )
        let alpha = Double(pixel[3]) / 255
        guard alpha > 0 else { return nil }
        // The render is premultiplied; undo it so a half-transparent cover keeps its hue.
        return ArtworkRGB(
            red: Double(pixel[0]) / 255 / alpha,
            green: Double(pixel[1]) / 255 / alpha,
            blue: Double(pixel[2]) / 255 / alpha
        )
    }

    /// The accent for a cover: its average, lifted until it reads on black.
    static func accent(from data: Data) -> ArtworkRGB? {
        average(of: data).map { lifted($0) }
    }

    /// Raise brightness (keeping hue and saturation) until the colour reaches
    /// `minimumContrast` on black; if full brightness is not enough, blend toward white.
    /// A colour that already reads is returned unchanged.
    static func lifted(_ color: ArtworkRGB, minimumContrast: Double = ArtworkColor.minimumContrast) -> ArtworkRGB {
        guard color.contrastOnBlack < minimumContrast else { return color }
        let hsb = hsb(of: color)
        let step = 0.02
        var value = hsb.brightness
        while value < 1 {
            value = min(1, value + step)
            let candidate = rgb(hue: hsb.hue, saturation: hsb.saturation, brightness: value)
            if candidate.contrastOnBlack >= minimumContrast { return candidate }
        }
        var mix = 0.0
        let bright = rgb(hue: hsb.hue, saturation: hsb.saturation, brightness: 1)
        while mix < 1 {
            mix = min(1, mix + step)
            let candidate = ArtworkRGB(
                red: bright.red + (1 - bright.red) * mix,
                green: bright.green + (1 - bright.green) * mix,
                blue: bright.blue + (1 - bright.blue) * mix
            )
            if candidate.contrastOnBlack >= minimumContrast { return candidate }
        }
        return .white
    }

    // MARK: HSB

    struct HSB: Equatable {
        var hue: Double
        var saturation: Double
        var brightness: Double
    }

    static func hsb(of color: ArtworkRGB) -> HSB {
        let maxChannel = max(color.red, color.green, color.blue)
        let minChannel = min(color.red, color.green, color.blue)
        let delta = maxChannel - minChannel
        let saturation = maxChannel == 0 ? 0 : delta / maxChannel
        var hue = 0.0
        if delta > 0 {
            switch maxChannel {
            case color.red: hue = ((color.green - color.blue) / delta).truncatingRemainder(dividingBy: 6)
            case color.green: hue = (color.blue - color.red) / delta + 2
            default: hue = (color.red - color.green) / delta + 4
            }
            hue /= 6
            if hue < 0 { hue += 1 }
        }
        return HSB(hue: hue, saturation: saturation, brightness: maxChannel)
    }

    static func rgb(hue: Double, saturation: Double, brightness: Double) -> ArtworkRGB {
        let scaled = (hue - hue.rounded(.down)) * 6
        let sector = Int(scaled) % 6
        let fraction = scaled - Double(Int(scaled))
        let low = brightness * (1 - saturation)
        let falling = brightness * (1 - saturation * fraction)
        let rising = brightness * (1 - saturation * (1 - fraction))
        switch sector {
        case 0: return ArtworkRGB(red: brightness, green: rising, blue: low)
        case 1: return ArtworkRGB(red: falling, green: brightness, blue: low)
        case 2: return ArtworkRGB(red: low, green: brightness, blue: rising)
        case 3: return ArtworkRGB(red: low, green: falling, blue: brightness)
        case 4: return ArtworkRGB(red: rising, green: low, blue: brightness)
        default: return ArtworkRGB(red: brightness, green: low, blue: falling)
        }
    }
}
