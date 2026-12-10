// SPDX-License-Identifier: GPL-2.0-or-later

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The ink calibration page: 41 patches, at ink levels from 0 % to 100 % every 2.5 %, headed by how they print.
///
/// It is what the user reads the ink levels off: which ink level looks like which darkness on this printer. So it
/// prints with no ink levels of its own, the driver's straight line, and each patch asks for exactly its ink level,
/// the toner the ink curve would hand on. Only what changes how an ink level looks goes with it: the dithering and
/// the toner saving, at Normal quality. Each patch is 1.5 cm square, enough to judge a grey and little toner to spend,
/// in six rows of seven; the last has six.
///
/// It goes to the printer application as a greyscale PNG, which PAPPL rasterises itself. The PNG carries its
/// resolution, so with `print-scaling=none` it prints at its true size, centred on the sheet: 7.5 × 10 inches, which
/// fits the imageable area of both A4 and Letter. The image is that tall, mostly paper, only so that the patches land
/// at the top of the sheet; white costs no toner.
struct CalibrationPage: Sendable {
    /// The patches, as ink levels in percent.
    static let steps = Array(stride(from: 0.0, through: 100, by: 2.5))
    /// The patches in a row.
    static let perRow = 7
    /// The image's resolution.
    static let pixelsPerInch = 300
    /// The image's size, in points.
    static let size = CGSize(width: 540, height: 720)
    /// The image's size, in pixels.
    static var pixelSize: (width: Int, height: Int) {
        (Int(size.width) * pixelsPerInch / 72, Int(size.height) * pixelsPerInch / 72)
    }

    /// The settings being edited, whose dithering and toner saving the page prints with: not their ink levels.
    var settings: PrinterSettings
    /// The print style's name, as people see it, such as "Atkinson".
    var styleTitle: String
    /// The driver's version, if it is installed.
    var driverVersion: String?
    /// When the page was made.
    var date: Date

    /// How the page prints, as the job's own settings: the settings' dithering and Normal's toner saving, the
    /// straight ink line whatever the settings' ink levels, in Normal quality and at its true size.
    static func jobAttributes(_ settings: PrinterSettings) -> [IPPAttribute] {
        func attribute(_ name: String, _ value: IPPValue) -> IPPAttribute {
            IPPAttribute(group: IPPTag.jobAttributes, name: name, values: [value])
        }
        let straight = PrinterSettings.defaults
        return [
            attribute("print-style", .string(tag: IPPTag.keyword, settings.style)),
            attribute("toner-save-normal", .boolean(settings.tonerSaveNormal)),
            attribute("ink-mid-point", .integer(PrinterSettings.tenths(straight.inkMidPoint))),
            attribute("ink-saturation-point", .integer(PrinterSettings.tenths(straight.inkSaturationPoint))),
            attribute("print-quality", .enumeration(4)),
            attribute("print-scaling", .string(tag: IPPTag.keyword, "none")),
        ]
    }

    /// The grey a patch is drawn in, 0 black to 255 white: the one the driver turns into the toner nearest that ink
    /// level, in percent.
    static func gray(inkLevel: Double) -> UInt8 {
        let target = lround(inkLevel * 255 / 100)
        let best = tonerOfGray.indices.min { abs(tonerOfGray[$0] - target) < abs(tonerOfGray[$1] - target) }
        return UInt8(best ?? 255)
    }

    /// The toner the driver makes of each grey.
    private static let tonerOfGray = (0 ... 255).map { LaserCurve.toner(gray: UInt8($0)) }

    /// An ink level as the page labels it, always to a tenth, as the app shows it: "50.0 %", "52.5 %".
    static func label(_ inkLevel: Double) -> String {
        String(format: "%.1f %%", inkLevel)
    }

    /// A patch's side, in points: 1.5 cm.
    static let patchSide: CGFloat = 1.5 / 2.54 * 72
    /// The paper between two patches, in points.
    static let patchGap: CGFloat = 12

    /// The room from one row of patches to the next, in points: a patch and its label.
    static let rowPitch: CGFloat = patchSide + 30

    /// Where a patch is, in points from the image's top left corner: in rows of seven under the heading, centred.
    static func patch(_ index: Int) -> CGRect {
        let row = index / perRow
        let column = index % perRow
        let widest = CGFloat(perRow) * patchSide + CGFloat(perRow - 1) * patchGap
        let left = (size.width - widest) / 2
        return CGRect(
            x: left + CGFloat(column) * (patchSide + patchGap),
            y: 100 + CGFloat(row) * rowPitch,
            width: patchSide,
            height: patchSide
        )
    }

    /// The page as a PNG, or `nil` if it can't be drawn.
    func png() -> Data? {
        let (width, height) = Self.pixelSize
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else {
            return nil
        }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Points, from the top left corner, as patch(_:) gives them.
        context.scaleBy(x: CGFloat(Self.pixelsPerInch) / 72, y: CGFloat(Self.pixelsPerInch) / 72)
        draw(in: context)

        guard let image = context.makeImage() else {
            return nil
        }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        let properties = [
            kCGImagePropertyDPIWidth: Self.pixelsPerInch,
            kCGImagePropertyDPIHeight: Self.pixelsPerInch,
        ] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else {
            return nil
        }
        return data as Data
    }

    /// Draws the heading and the patches, in points from the bottom left corner.
    private func draw(in context: CGContext) {
        let height = Self.size.height
        let title = CTFontCreateWithName("Times-Bold" as CFString, 20, nil)
        let body = CTFontCreateWithName("Times-Roman" as CFString, 11, nil)
        let label = CTFontCreateWithName("Times-Roman" as CFString, 11, nil)

        Self.text("Ink calibration", font: title, x: 0, baseline: height - 20, in: context)
        Self.text(summary, font: body, x: 0, baseline: height - 42, in: context)
        Self.text(
            "No ink levels applied: each square prints at the ink level under it.",
            font: body,
            x: 0,
            baseline: height - 58,
            in: context
        )
        Self.text(stamp, font: body, x: 0, baseline: height - 74, in: context)

        for (index, level) in Self.steps.enumerated() {
            let patch = Self.patch(index)
            // Flipped from the top left corner to CoreGraphics' bottom left.
            let rect = CGRect(x: patch.minX, y: height - patch.maxY, width: patch.width, height: patch.height)
            // Hard edges: a patch is one grey, with no antialiased rim of others.
            context.setShouldAntialias(false)
            context.setFillColor(gray: CGFloat(Self.gray(inkLevel: level)) / 255, alpha: 1)
            context.fill(rect)
            // The outline, so the white patch has edges too.
            context.setStrokeColor(gray: 0, alpha: 1)
            context.setLineWidth(0.5)
            context.stroke(rect)
            context.setShouldAntialias(true)
            Self.text(Self.label(level), font: label, x: patch.midX, baseline: rect.minY - 14, anchor: 0.5, in: context)
        }
    }

    /// How it prints, in a line.
    private var summary: String {
        let toner = settings.tonerSaveNormal ? "toner save on" : "toner save off"
        return "\(styleTitle) dithering, Normal quality, \(toner)."
    }

    /// The driver and the date, in a line.
    private var stamp: String {
        let when = date.formatted(
            .dateTime.day().month(.wide).year().hour().minute().locale(Locale(identifier: "en_GB"))
        )
        return "Sister HL2030 \(driverVersion ?? "(version unknown)"), \(when)."
    }

    /// Draws a line of text in black, with the point `anchor` of the way along it at `x`: 0 starts there, 0.5 centres
    /// it, 1 ends there.
    private static func text(
        _ string: String,
        font: CTFont,
        x: CGFloat,
        baseline: CGFloat,
        anchor: CGFloat = 0,
        in context: CGContext
    ) {
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        context.textMatrix = .identity
        context.textPosition = CGPoint(x: x - anchor * width, y: baseline)
        CTLineDraw(line, context)
    }
}

/// The driver's laser curve for a grey page: how much toner each sGray value asks for, before any ink levels. A copy of
/// `device_gray_to_toner` in `src/encoder/halftone.cc`, which `CalibrationPageTests` holds it to through
/// `sister-preview --toner-table`.
enum LaserCurve {
    /// The toner, 0 to 255, a grey asks for, 0 black to 255 white.
    static func toner(gray: UInt8) -> Int {
        // sRGB to linear light and back: for a neutral the luminance weights sum to 1, so this is the round trip the
        // driver makes, rounding and all.
        let value = Float(gray) / 255
        let linear = value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        let luminance = min(max(0.2126 * linear + 0.7152 * linear + 0.0722 * linear, 0), 1)
        let encoded = luminance <= 0.0031308 ? luminance * 12.92 : 1.055 * pow(luminance, 1 / 2.4) - 0.055
        return coverage(blackness: 1 - encoded)
    }

    /// Highlights near gamma 1, shadows and midtones blending to gamma 1.8.
    private static func coverage(blackness: Float) -> Int {
        let highlightGamma: Float = 1.0
        let shadowGamma: Float = 1.8
        let blendStart: Float = 0.12
        let blendSpan: Float = 0.55
        let blackness = min(max(blackness, 0), 1)
        var t = min(max((blackness - blendStart) / blendSpan, 0), 1)
        t = t * t * (3 - 2 * t)
        let gamma = highlightGamma + (shadowGamma - highlightGamma) * t
        return min(max(lround(Double(pow(blackness, gamma) * 255)), 0), 255)
    }
}
