// SPDX-License-Identifier: GPL-2.0-or-later

import CoreGraphics
import Foundation
import ImageIO
@testable import SisterHL2030
import Testing

/// The driver's encoder, linked into the app: its styles, its cells, and the samples it draws.
struct DitheringTests {
    @Test func listsTheDriversStylesWithTheirTitlesAndCells() {
        #expect(Dithering.styles == [
            Dithering.Style(style: "pencil", title: "Atkinson", hasCell: false),
            Dithering.Style(style: "newspaper", title: "Halftone", hasCell: true),
        ])
        #expect(Dithering.cells == 3 ... 7)
        #expect(Dithering.title(of: "newspaper") == "Halftone")
        #expect(Dithering.title(of: "something-new") == "something-new")
    }

    @Test func drawsEachStyleDotForDotAt800By560() throws {
        for style in Dithering.styles {
            let image = try #require(Self.image(Dithering.sample(style: style.style, cell: 4)))
            #expect(image.width == 800 && image.height == 560, "\(style.style)")
        }
        #expect(Dithering.sample(style: "nothing", cell: 4) == nil)
    }

    @Test func redrawsTheHalftoneForEachCellAndAtkinsonNot() throws {
        let halftone = Dithering.cells.map { Dithering.sample(style: "newspaper", cell: $0) }
        #expect(Set(halftone).count == Dithering.cells.count, "every cell draws a different screen")
        #expect(Dithering.sample(style: "pencil", cell: 3) == Dithering.sample(style: "pencil", cell: 7))
        // Out of range is the nearest cell, as in the driver.
        #expect(Dithering.sample(style: "newspaper", cell: 99) == Dithering.sample(style: "newspaper", cell: 7))
    }

    @Test func drawsASampleQuicklyEnoughToFollowASlider() {
        _ = Dithering.sample(style: "newspaper", cell: 4)
        let clock = ContinuousClock()
        let took = clock.measure { _ = Dithering.sample(style: "newspaper", cell: 5) }
        #expect(took < .milliseconds(150), "a sample took \(took)")
    }

    /// The image in a sample's `data:` URL.
    private static func image(_ url: String?) -> CGImage? {
        guard let url, url.hasPrefix("data:image/png;base64,"),
              let data = Data(base64Encoded: String(url.dropFirst("data:image/png;base64,".count))),
              let source = CGImageSourceCreateWithData(data as CFData, nil)
        else {
            return nil
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
