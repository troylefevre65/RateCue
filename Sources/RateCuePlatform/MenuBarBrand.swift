// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreText

/// What RateCue's menu bar item carries besides a format: the mark from the app icon, the app's name
/// when there is no format to show, and the notice that leads the item when there is one.
public enum MenuBarBrand {
    /// The name beside the mark when there is no format to show: Monitor Apple Music is off, nothing is
    /// playing, or both fields are hidden. Set it to `nil` to show the mark alone in those states.
    public static let idleName: String? = "RateCue"

    /// Whether the mark is drawn in the app icon's colors while RateCue is watching Music. With `false`
    /// it is drawn in the menu bar's own color in every state.
    public static let inColor = true

    /// How the mark is drawn.
    public enum Style: Equatable, Sendable {
        /// One color, chosen by the menu bar: black on a light bar, white on a dark one, dimmed with the
        /// button.
        case template
        /// The app icon's colors, in the set made for a dark or a light menu bar.
        case color(darkBar: Bool)
    }

    /// In color while Monitor Apple Music is on. With it off the mark has no color, and is dimmed with
    /// the rest of the item.
    public static func style(monitoring: Bool, darkBar: Bool, inColor: Bool = MenuBarBrand.inColor) -> Style {
        inColor && monitoring ? .color(darkBar: darkBar) : .template
    }

    /// The colors of the mark, as hexadecimal sRGB: the waveform at the bottom and at the top of the
    /// mark, and one color for the line, the ring, the dot and the ticks.
    public struct Colors: Equatable, Sendable {
        public let waveBottom: UInt32
        public let waveTop: UInt32
        public let target: UInt32
    }

    /// On a dark menu bar, the colors are the app icon's own, read from `Branding/RateCue-Icon-1024.png`:
    /// a cyan waveform and a gold target. On a light bar the cyan would all but vanish, so each color is
    /// a darker one of the same hue. The target is gold in both sets, not the orange of an estimate: the
    /// mark's colors never change, and say nothing about the reading.
    public static func colors(darkBar: Bool) -> Colors {
        darkBar
            ? Colors(waveBottom: 0x00D6FE, waveTop: 0x2FFAFE, target: 0xFEC130)
            : Colors(waveBottom: 0x007FB4, waveTop: 0x00A6D8, target: 0xC08F00)
    }

    static func color(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
    }

    // The mark's measures, in points from the bottom left corner. The menu bar is 22 or 24 points high.
    static let height: CGFloat = 16
    static let inset: CGFloat = 1
    static let barWidth: CGFloat = 1
    static let barGap: CGFloat = 1
    /// The height of each bar of the waveform, from the left. The icon's waveform has eleven bars, whose
    /// heights are these parts of the tallest: 0.08, 0.19, 0.33, 0.52, 0.72, 1, 0.73, 0.51, 0.33, 0.17
    /// and 0.08. They are kept, made symmetric, and rounded to half points so that their ends are sharp.
    static let waveHeights: [CGFloat] = [1, 2.5, 4.5, 7, 10, 14, 10, 7, 4.5, 2.5, 1]
    static let stroke: CGFloat = 1.1
    static let ringRadius: CGFloat = 3.75
    static let dotRadius: CGFloat = 1.25
    static let connector: CGFloat = 1.75
    static let tickGap: CGFloat = 1

    /// Where the waveform ends and the line to the ring begins.
    static var barsEnd: CGFloat {
        CGFloat(waveHeights.count) * barWidth + CGFloat(waveHeights.count - 1) * barGap
    }

    /// The middle of the target ring.
    public static var ringCenter: NSPoint {
        NSPoint(x: barsEnd + connector + ringRadius, y: height / 2)
    }

    /// In points. As wide as the mark: the right tick ends where the image does.
    public static var markSize: NSSize {
        NSSize(width: (ringCenter.x + height / 2 - inset).rounded(.up), height: height)
    }

    /// The bars of the waveform, from the left, each centered on the middle line.
    public static var bars: [NSRect] {
        waveHeights.enumerated().map { index, tall in
            NSRect(x: CGFloat(index) * (barWidth + barGap), y: (height - tall) / 2, width: barWidth, height: tall)
        }
    }

    /// What leads the item when there is more to say than the format. It stands to the left of RateCue's
    /// mark, in the same image, so that the mark and the format beside it stay together. There is one at
    /// a time.
    public enum Notice: CaseIterable, Sendable {
        /// Something the listener can put right: Music's volume slider below full scale, another app that
        /// switches the device, a device write that failed.
        case warning
        /// Music makes this track quieter by itself, as it does to most tracks of a station. See
        /// `MusicLevel`.
        case turnedDown
        /// Music makes this track louder by itself.
        case turnedUp

        /// Its character, in the menu bar, in `menuTitle` and first in the menu's line about it.
        public var symbol: String {
            switch self {
            case .warning: "⚠"
            case .turnedDown: "↓"
            case .turnedUp: "↑"
            }
        }

        /// What VoiceOver reads after the rest. Nil for the warning mark, which it reads by its name.
        public var spoken: String? {
            switch self {
            case .warning: nil
            case .turnedDown: "Music turns this track down."
            case .turnedUp: "Music turns this track up."
            }
        }
    }

    /// What leads the item. What the listener can put right goes before what Music does by itself.
    public static func notice(warning: Bool, level: Notice?) -> Notice? { warning ? .warning : level }

    /// The space between a notice and RateCue's mark, in points.
    static let noticeGap: CGFloat = 4

    /// A notice as a line of text, as a monochrome glyph in the menu bar's font. The arrows are drawn
    /// heavier than the font has them: they are thin beside RateCue's mark.
    private static func line(_ notice: Notice, _ color: NSColor) -> CTLine {
        let font = NSFont.menuBarFont(ofSize: 0)
        return CTLineCreateWithAttributedString(NSAttributedString(
            string: notice.symbol + (notice == .warning ? "\u{FE0E}" : ""),
            attributes: [
                .font: notice == .warning ? font : NSFont.systemFont(ofSize: font.pointSize, weight: .semibold),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
            ]
        ))
    }

    private static let inks: [Notice: CGRect] = Dictionary(uniqueKeysWithValues: Notice.allCases.map { notice in
        let line = line(notice, .black)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // A glyph with no outline has no path to measure: take the line's own bounds.
        let measured = !ink.isNull && ink.width >= 1 && ink.height >= 1
        return (notice, measured ? ink : CTLineGetBoundsWithOptions(line, .useOpticalBounds))
    })

    /// Where the ink of a notice lies, measured from the start of its line and from its baseline.
    static func ink(_ notice: Notice) -> CGRect { inks[notice] ?? .zero }

    /// A notice's color beside a colored mark, as hexadecimal sRGB: red for what can be put right, and
    /// violet for what Music does by itself, the violet that RateCue Remote shows it in. Neither is a
    /// color of the mark or of a format. In the `template` style the menu bar colors it with the rest.
    public static func color(of notice: Notice, darkBar: Bool) -> UInt32 {
        switch notice {
        case .warning: darkBar ? 0xFF453A : 0xD70015
        case .turnedDown, .turnedUp: darkBar ? 0xC4A7FF : 0x6B3FC9
        }
    }

    /// How far RateCue's mark stands from the left of the image: nothing without a notice, and the
    /// notice and a space with one. A whole number of points, so that the mark's bars stay sharp.
    public static func markOrigin(_ notice: Notice?) -> CGFloat {
        notice.map { (ink($0).width + noticeGap).rounded(.up) } ?? 0
    }

    /// In points: the mark, and a notice to its left when there is one.
    public static func imageSize(_ notice: Notice?) -> NSSize {
        NSSize(width: markOrigin(notice) + markSize.width, height: height)
    }

    /// The menu bar item as text, which `menu-status` gives as `menuTitle`: the notice first, as in the
    /// menu bar, then the text beside RateCue's mark. The mark itself has no character.
    public static func itemText(_ title: String, notice: Notice?) -> String {
        [notice?.symbol, title.isEmpty ? nil : title].compactMap { $0 }.joined(separator: " ")
    }

    /// The app icon's waveform joined to its target ring, with a notice to its left when there is one.
    /// In the `template` style it is a template image, so the menu bar draws it in its own color, light
    /// or dark, and dims it with the button. In color it is an ordinary image.
    @MainActor
    public static func mark(_ style: Style = .template, notice: Notice? = nil) -> NSImage {
        let image = NSImage(size: imageSize(notice), flipped: false) { _ in
            draw(style, notice: notice)
            return true
        }
        image.isTemplate = style == .template
        image.accessibilityDescription = "RateCue"
        return image
    }

    /// Draws the image in the current graphics context, in a space of `imageSize(_:)`: the notice when
    /// there is one, then RateCue's mark. In the `template` style both are black. Otherwise the mark has
    /// the icon's colors and the notice its own.
    public static func draw(_ style: Style = .template, notice: Notice? = nil) {
        guard let notice else { return drawMark(style) }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        if let context = NSGraphicsContext.current?.cgContext {
            let color: NSColor = switch style {
            case .template: .black
            case let .color(darkBar): color(Self.color(of: notice, darkBar: darkBar))
            }
            // The ink starts at the left edge and is centered on the middle line, as the waveform is.
            let ink = ink(notice)
            context.textMatrix = .identity
            context.textPosition = CGPoint(x: -ink.minX, y: (height - ink.height) / 2 - ink.minY)
            CTLineDraw(line(notice, color), context)
        }
        let shift = NSAffineTransform()
        shift.translateX(by: markOrigin(notice), yBy: 0)
        shift.concat()
        drawMark(style)
    }

    /// Draws RateCue's mark in the current graphics context, in a space of `markSize`: in black for
    /// the `template` style, and in the icon's colors otherwise.
    private static func drawMark(_ style: Style) {
        let colors: Colors? = switch style {
        case .template: nil
        case let .color(darkBar): Self.colors(darkBar: darkBar)
        }
        let target = colors.map { color($0.target) } ?? .black
        let center = ringCenter
        // The line from the waveform's last bar to the ring. It starts inside the bar so that no seam
        // shows, and is drawn first so that the bar covers that part of it.
        target.set()
        NSBezierPath(rect: NSRect(
            x: barsEnd - barWidth / 2, y: center.y - stroke / 2,
            width: connector + barWidth / 2 + stroke / 2, height: stroke
        )).fill()

        let wave = NSBezierPath()
        for bar in bars {
            let radius = min(barWidth, bar.height) / 2
            wave.appendRoundedRect(bar, xRadius: radius, yRadius: radius)
        }
        if let colors, let gradient = NSGradient(starting: color(colors.waveBottom), ending: color(colors.waveTop)) {
            // One run of color from the bottom of the mark to its top, as in the icon: a short bar in
            // the middle takes the middle of it.
            NSGraphicsContext.saveGraphicsState()
            wave.addClip()
            gradient.draw(in: NSRect(x: 0, y: inset, width: barsEnd, height: height - 2 * inset), angle: 90)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            NSColor.black.set()
            wave.fill()
        }

        target.set()
        let ring = NSBezierPath(ovalIn: NSRect(
            x: center.x - ringRadius + stroke / 2, y: center.y - ringRadius + stroke / 2,
            width: 2 * ringRadius - stroke, height: 2 * ringRadius - stroke
        ))
        ring.lineWidth = stroke
        ring.stroke()
        NSBezierPath(ovalIn: NSRect(
            x: center.x - dotRadius, y: center.y - dotRadius, width: 2 * dotRadius, height: 2 * dotRadius
        )).fill()
        // Ticks above, below and to the right of the ring, as far out as the tallest bar reaches.
        let near = ringRadius + tickGap
        let far = height / 2 - inset
        for (dx, dy) in [(0.0, 1.0), (0.0, -1.0), (1.0, 0.0)] {
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: center.x + dx * (near + stroke / 2), y: center.y + dy * (near + stroke / 2)))
            tick.line(to: NSPoint(x: center.x + dx * (far - stroke / 2), y: center.y + dy * (far - stroke / 2)))
            tick.lineWidth = stroke
            tick.lineCapStyle = .round
            tick.stroke()
        }
    }
}
