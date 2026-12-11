// SPDX-License-Identifier: GPL-2.0-or-later

@testable import SisterHL2030
import CoreGraphics
import Foundation
import ImageIO
import Testing

/// The driver's encoder, linked into the app: its styles, their size settings, and the samples it draws.
struct DitheringTests {
    @Test func listsTheDriversStylesWithTheirTitlesAndSizes() throws {
        #expect(Dithering.styles.map(\.style) == ["pencil", "newspaper", "floyd-steinberg", "bayer", "sunflower"])
        #expect(Dithering.styles.map(\.title) == ["Atkinson", "Halftone", "Floyd-Steinberg", "Bayer", "Sunflower"])
        #expect(Dithering.size(of: "pencil") == nil)
        #expect(Dithering.size(of: "newspaper") == Dithering.Size(
            attribute: "halftone-cell",
            title: "Cell Size",
            values: [3, 4, 5, 6, 7],
            calibrated: 4,
            descriptions: ["3 (141 lpi)", "4 (106 lpi)", "5 (85 lpi)", "6 (71 lpi)", "7 (61 lpi)"],
            recommended: nil
        ))
        let dot = try #require(Dithering.size(of: "floyd-steinberg"))
        #expect(dot.attribute == "floyd-steinberg-dot" && dot.title == "Dot Size")
        #expect(dot.values == [1, 2, 3] && dot.calibrated == 1)
        #expect(dot.descriptions == ["1 (600 dpi)", "2 (300 dpi)", "3 (200 dpi)"])
        let matrix = try #require(Dithering.size(of: "bayer"))
        #expect(matrix.attribute == "bayer-matrix" && matrix.title == "Matrix Size")
        #expect(matrix.values == [2, 4, 8, 16] && matrix.calibrated == 8)
        #expect(matrix.descriptions[2] == "8 × 8 (65 levels)")
        let seed = try #require(Dithering.size(of: "sunflower"))
        #expect(seed.attribute == "sunflower-seed" && seed.title == "Seed Spacing")
        #expect(seed.values == [4, 5, 6, 8, 10, 12] && seed.calibrated == 6)
        // Sunflower is the default, and the one style marked as recommended, with its calibrated spacing.
        #expect(Dithering.styles.filter(\.recommended).map(\.style) == ["sunflower"])
        #expect(seed.recommended == 6 && Dithering.sizes.filter { $0.recommended != nil }.count == 1)
        #expect(PrinterSettings.defaults.style == "sunflower")
        #expect(seed.descriptions == [
            "4 (150 lpi)", "5 (120 lpi)", "6 (100 lpi)", "8 (75 lpi)", "10 (60 lpi)", "12 (50 lpi)",
        ])
        #expect(Dithering.title(of: "newspaper") == "Halftone")
        #expect(Dithering.title(of: "something-new") == "something-new")
    }

    @Test func drawsEachStyleDotForDotAt800By560() throws {
        for style in Dithering.styles {
            let image = try #require(Self.image(Dithering.sample(
                style: style.style,
                size: style.size?.calibrated ?? 0
            )))
            #expect(image.width == 800 && image.height == 560, "\(style.style)")
        }
        #expect(Dithering.sample(style: "nothing", size: 4) == nil)
    }

    @Test func redrawsEachStyleForEachOfItsSizesAndAtkinsonNot() throws {
        for style in Dithering.styles {
            guard let size = style.size else { continue }
            let samples = size.values.map { Dithering.sample(style: style.style, size: $0) }
            #expect(Set(samples).count == size.values.count, "every \(style.style) size draws a different pattern")
            // Any other size is the nearest, as in the driver.
            let largest = try #require(size.values.last)
            #expect(Dithering.sample(style: style.style, size: 99) == Dithering.sample(
                style: style.style,
                size: largest
            ))
        }
        #expect(Dithering.sample(style: "pencil", size: 3) == Dithering.sample(style: "pencil", size: 7))
        #expect(
            Set(Dithering.styles.map { Dithering.sample(style: $0.style, size: $0.size?.calibrated ?? 0) }).count
                == Dithering.styles.count,
            "every style draws its own pattern"
        )
    }

    @Test func drawsASampleQuicklyEnoughToFollowASlider() {
        for style in Dithering.styles {
            guard let size = style.size, let first = size.values.first, let last = size.values.last else { continue }
            _ = Dithering.sample(style: style.style, size: first)
            let clock = ContinuousClock()
            let took = clock.measure { _ = Dithering.sample(style: style.style, size: last) }
            #expect(took < .milliseconds(150), "a \(style.style) sample took \(took)")
        }
    }

    /// The image in a sample's `data:` URL.
    private static func image(_ url: String?) -> CGImage? {
        guard let url, url.hasPrefix("data:image/png;base64,"),
              let data = Data(base64Encoded: String(url.dropFirst("data:image/png;base64,".count))),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
