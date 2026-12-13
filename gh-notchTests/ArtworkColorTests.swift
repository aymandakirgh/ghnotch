import AppKit
@testable import gh_notch
import XCTest

final class ArtworkColorTests: XCTestCase {

    /// A solid PNG, optionally split into two halves, so the expected average is known.
    private struct Tone {
        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
    }

    private func png(_ left: Tone, _ right: Tone? = nil, alpha: CGFloat = 1) -> Data {
        let side = 64
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        )
        guard let rep else { return Data() }
        for x in 0..<side {
            let tone = (x < side / 2 ? left : right) ?? left
            for y in 0..<side {
                let color = NSColor(deviceRed: tone.red, green: tone.green, blue: tone.blue, alpha: alpha)
                rep.setColor(color, atX: x, y: y)
            }
        }
        return rep.representation(using: .png, properties: [:]) ?? Data()
    }

    // MARK: averaging

    func testAverageOfASolidImageIsThatColour() throws {
        let average = try XCTUnwrap(ArtworkColor.average(of: png(Tone(red: 0.8, green: 0.2, blue: 0.1))))
        XCTAssertEqual(average.red, 0.8, accuracy: 0.03)
        XCTAssertEqual(average.green, 0.2, accuracy: 0.03)
        XCTAssertEqual(average.blue, 0.1, accuracy: 0.03)
    }

    func testAverageOfTwoHalvesIsTheirMidpoint() throws {
        let data = png(Tone(red: 1, green: 0, blue: 0), Tone(red: 0, green: 0, blue: 1))
        let average = try XCTUnwrap(ArtworkColor.average(of: data))
        // CIAreaAverage mixes in linear light: half red and half blue average to 0.5 linear,
        // which is 0.735 in sRGB. Physically right, and a touch brighter than a naive mean.
        XCTAssertEqual(average.red, 0.735, accuracy: 0.03)
        XCTAssertEqual(average.green, 0, accuracy: 0.03)
        XCTAssertEqual(average.blue, 0.735, accuracy: 0.03)
    }

    func testUndecodableOrEmptyDataGivesNoColour() {
        XCTAssertNil(ArtworkColor.average(of: Data()))
        XCTAssertNil(ArtworkColor.average(of: Data([0, 1, 2, 3])))
        XCTAssertNil(ArtworkColor.accent(from: Data("not an image".utf8)))
    }

    func testAFullyTransparentImageGivesNoColour() {
        XCTAssertNil(ArtworkColor.average(of: png(Tone(red: 1, green: 1, blue: 1), alpha: 0)))
    }

    // MARK: contrast lift

    func testContrastOfBlackAndWhite() {
        XCTAssertEqual(ArtworkRGB(red: 0, green: 0, blue: 0).contrastOnBlack, 1, accuracy: 1e-9)
        XCTAssertEqual(ArtworkRGB.white.contrastOnBlack, 21, accuracy: 1e-9)
    }

    func testADarkColourIsLiftedUntilItReadsOnBlack() {
        let navy = ArtworkRGB(red: 0.05, green: 0.08, blue: 0.3)
        XCTAssertLessThan(navy.contrastOnBlack, ArtworkColor.minimumContrast)
        let lifted = ArtworkColor.lifted(navy)
        XCTAssertGreaterThanOrEqual(lifted.contrastOnBlack, ArtworkColor.minimumContrast)
        // Same hue family: blue stays the dominant channel.
        XCTAssertGreaterThan(lifted.blue, lifted.red)
        XCTAssertGreaterThan(lifted.blue, lifted.green)
    }

    func testABrightColourIsLeftAlone() {
        let coral = ArtworkRGB(red: 1, green: 0.5, blue: 0.4)
        XCTAssertEqual(ArtworkColor.lifted(coral), coral)
    }

    func testPureBlueNeedsMoreThanBrightnessAndStillReaches() {
        let blue = ArtworkRGB(red: 0, green: 0, blue: 1)
        let lifted = ArtworkColor.lifted(blue)
        XCTAssertGreaterThanOrEqual(lifted.contrastOnBlack, ArtworkColor.minimumContrast)
    }

    func testBlackAndNearBlackLiftToAReadableGrey() {
        for tone in [0.0, 0.02] {
            let lifted = ArtworkColor.lifted(ArtworkRGB(red: tone, green: tone, blue: tone))
            XCTAssertGreaterThanOrEqual(lifted.contrastOnBlack, ArtworkColor.minimumContrast)
            XCTAssertEqual(lifted.red, lifted.green, accuracy: 1e-9) // neutral stays neutral
            XCTAssertEqual(lifted.green, lifted.blue, accuracy: 1e-9)
        }
    }

    func testAccentFromADarkCoverIsLiftedAndFromABrightCoverIsNot() throws {
        let dark = try XCTUnwrap(ArtworkColor.accent(from: png(Tone(red: 0.05, green: 0.05, blue: 0.25))))
        XCTAssertGreaterThanOrEqual(dark.contrastOnBlack, ArtworkColor.minimumContrast)
        let bright = try XCTUnwrap(ArtworkColor.accent(from: png(Tone(red: 1, green: 0.6, blue: 0.2))))
        XCTAssertEqual(bright.red, 1, accuracy: 0.03)
        XCTAssertEqual(bright.green, 0.6, accuracy: 0.03)
    }

    // MARK: HSB round trip

    func testHSBRoundTrip() {
        let samples = [
            ArtworkRGB(red: 0.9, green: 0.1, blue: 0.3), ArtworkRGB(red: 0.1, green: 0.8, blue: 0.2),
            ArtworkRGB(red: 0.2, green: 0.3, blue: 0.9), ArtworkRGB(red: 0.5, green: 0.5, blue: 0.5)
        ]
        for color in samples {
            let hsb = ArtworkColor.hsb(of: color)
            let back = ArtworkColor.rgb(hue: hsb.hue, saturation: hsb.saturation, brightness: hsb.brightness)
            XCTAssertEqual(back.red, color.red, accuracy: 1e-9)
            XCTAssertEqual(back.green, color.green, accuracy: 1e-9)
            XCTAssertEqual(back.blue, color.blue, accuracy: 1e-9)
        }
    }

    func testNonFiniteComponentsClampToZero() {
        let color = ArtworkRGB(red: .nan, green: 2, blue: -1)
        XCTAssertEqual(color, ArtworkRGB(red: 0, green: 1, blue: 0))
    }
}
