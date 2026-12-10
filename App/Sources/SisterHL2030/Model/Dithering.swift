// SPDX-License-Identifier: GPL-2.0-or-later

import CoreGraphics
import Foundation
import ImageIO
import SisterEncoder
import UniformTypeIdentifiers

/// The driver's dithering algorithms, from its encoder, which the app links: their names, their cells, and what each
/// makes of the test image.
///
/// Everything comes from the encoder's list of screens, so a new algorithm in the driver shows up here, sample and
/// all, with nothing to add to the app.
enum Dithering {
    /// A print style as the encoder describes it.
    struct Style: Codable, Equatable, Sendable {
        /// Its `print-style` keyword, such as `pencil`.
        let style: String
        /// What people see it called, such as "Atkinson".
        let title: String
        /// Whether it takes a halftone cell, the `halftone-cell` setting.
        let hasCell: Bool
    }

    /// Every print style the encoder knows, in the driver's order.
    static let styles: [Style] = (0 ..< sister_style_count()).map { index in
        let style = sister_style_at(index)
        return Style(
            style: String(cString: style.style),
            title: String(cString: style.title),
            hasCell: style.has_cell
        )
    }

    /// The halftone cells a person can choose, as dot radii in printer dots.
    static let cells = Int(sister_halftone_cell_min()) ... Int(sister_halftone_cell_max())

    /// A style's name as people see it: its title, or the keyword itself for a style this app's encoder doesn't know.
    static func title(of style: String) -> String {
        styles.first { $0.style == style }?.title ?? style
    }

    /// Whether a style takes a halftone cell.
    static func hasCell(_ style: String) -> Bool {
        styles.first { $0.style == style }?.hasCell ?? false
    }

    /// The toner, 0 to 255, that the driver makes of a grey, 0 black to 255 white.
    static func toner(gray: UInt8) -> Int {
        Int(sister_gray_to_toner(gray))
    }

    /// What a style makes of the test image at a cell, one pixel per printer dot and without the transfer curve, as a
    /// PNG `data:` URL; or `nil` for a style the encoder doesn't know.
    ///
    /// The image is 800 × 560 pixels: 1.33 × 0.93 inches at 600 dpi.
    static func sample(style: String, cell: Int) -> String? {
        guard let source, let toner = dither(source, style: style, cell: cell) else {
            return nil
        }
        return png(toner: toner, width: source.width, height: source.height).map {
            "data:image/png;base64," + $0.base64EncodedString()
        }
    }

    /// The test image's pixels, as 8-bit RGBX in sRGB.
    private struct Pixels {
        let width: Int
        let height: Int
        let bytes: [UInt8]
    }

    /// The test image, read once.
    private static let source: Pixels? = {
        guard let url = Bundle.module.url(forResource: "test_target", withExtension: "png"),
              let file = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(file, 0, nil),
              let space = CGColorSpace(name: CGColorSpace.sRGB)
        else {
            return nil
        }
        let width = image.width
        let height = image.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else {
                return false
            }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? Pixels(width: width, height: height, bytes: bytes) : nil
    }()

    /// The test image dithered by the encoder: 0 for paper, 255 for toner.
    private static func dither(_ source: Pixels, style: String, cell: Int) -> [UInt8]? {
        var toner = [UInt8](repeating: 0, count: source.width * source.height)
        let done = source.bytes.withUnsafeBufferPointer { pixels in
            toner.withUnsafeMutableBufferPointer { out in
                sister_dither_rgb(
                    pixels.baseAddress,
                    source.width,
                    source.height,
                    source.width * 4,
                    4,
                    style,
                    UInt32(clamping: cell),
                    out.baseAddress
                )
            }
        }
        return done ? toner : nil
    }

    /// Dots as a 1-bit PNG: black where there is toner.
    private static func png(toner: [UInt8], width: Int, height: Int) -> Data? {
        let rowBytes = (width + 7) / 8
        var bits = [UInt8](repeating: 0xFF, count: rowBytes * height)
        for y in 0 ..< height {
            for x in 0 ..< width where toner[y * width + x] >= 128 {
                // In DeviceGray, 1 is white: a dot clears its bit.
                bits[y * rowBytes + x / 8] &= ~(0x80 >> UInt8(x % 8))
            }
        }
        guard let provider = CGDataProvider(data: Data(bits) as CFData),
              let image = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 1,
                  bitsPerPixel: 1,
                  bytesPerRow: rowBytes,
                  space: CGColorSpaceCreateDeviceGray(),
                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              )
        else {
            return nil
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
