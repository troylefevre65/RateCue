// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreText

/// What RateCue's menu bar item carries besides a format: the mark from the app icon, the app's name when
/// there is no format to show, the warning mark that leads the item, and the arrow that ends it.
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

    /// Leads the item, to the left of RateCue's mark, when there is something the listener can put right:
    /// Music's volume slider below full scale, another app that switches the device, a device write that
    /// failed. It is in `menuTitle` too, and first in the menu's line about it.
    public static let warning = "⚠"

    /// Stands after the format while Music makes the track quieter or louder by itself, as it does to most
    /// tracks of a station (`MusicLevel`). RateCue Remote has it in the same place.
    public enum LevelArrow: CaseIterable, Sendable {
        case down, up

        /// Its character, in the menu bar, in `menuTitle` and first in the menu's line about it.
        public var symbol: String {
            switch self {
            case .down: "↓"
            case .up: "↑"
            }
        }

        /// What VoiceOver reads for it, after the rest. An arrow read aloud says nothing.
        public var spoken: String {
            switch self {
            case .down: "Music turns this track down."
            case .up: "Music turns this track up."
            }
        }
    }

    /// The color of the warning mark beside a colored mark, as hexadecimal sRGB: red, for what can be put
    /// right. In the `template` style the menu bar colors it with the rest.
    public static func warningColor(darkBar: Bool) -> UInt32 { darkBar ? 0xFF453A : 0xD70015 }

    /// The color of the arrow: violet, for what Music does by itself, the violet that RateCue Remote shows
    /// it in. Neither this nor the red is a color of RateCue's mark or of a format.
    public static func arrowColor(darkBar: Bool) -> UInt32 { darkBar ? 0xC4A7FF : 0x6B3FC9 }

    /// The item's text: the format, or the name where there is none to show, and the arrow after it when
    /// there is one. The arrow is heavier than the text, in which it would be thin, and has its own color:
    /// the format keeps the color that says how sure it is.
    @MainActor
    public static func title(_ text: NSAttributedString, arrow: LevelArrow?, darkBar: Bool) -> NSAttributedString {
        guard let arrow else { return text }
        let title = NSMutableAttributedString(attributedString: text)
        if title.length > 0 { title.append(NSAttributedString(string: " ")) }
        let size = NSFont.menuBarFont(ofSize: 0).pointSize
        title.append(NSAttributedString(string: arrow.symbol, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: color(arrowColor(darkBar: darkBar))
        ]))
        return title
    }

    /// The menu bar item as text, which `menu-status` gives as `menuTitle`: the warning mark first, as in
    /// the menu bar, then the item's text. RateCue's mark has no character.
    public static func itemText(_ title: String, warning: Bool) -> String {
        [warning ? Self.warning : nil, title.isEmpty ? nil : title].compactMap { $0 }.joined(separator: " ")
    }

    /// Whether the item has RateCue's mark: while Show RateCue Mark is on, and whenever it would have
    /// nothing else. An item with nothing in it could not be clicked, and the option is in its menu.
    public static func showsMark(_ wanted: Bool, title: String) -> Bool { wanted || title.isEmpty }

    /// The space between the warning mark and RateCue's, in points.
    static let warningGap: CGFloat = 4

    /// The warning mark as a line of text: a monochrome glyph in the menu bar's font.
    private static func warningLine(_ color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(
            string: warning + "\u{FE0E}",
            attributes: [
                .font: NSFont.menuBarFont(ofSize: 0),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color.cgColor
            ]
        ))
    }

    /// Where the ink of the warning mark lies, measured from the start of its line and from its baseline.
    static let warningInk: CGRect = {
        let line = warningLine(.black)
        let ink = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        // A glyph with no outline has no path to measure: take the line's own bounds.
        let measured = !ink.isNull && ink.width >= 1 && ink.height >= 1
        return measured ? ink : CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    }()

    /// The item's image: RateCue's mark, the icon's waveform joined to its target ring, with the warning
    /// mark to its left when there is a warning. With the mark switched off it is the warning mark alone,
    /// or nothing.
    public struct Picture: Equatable, Sendable {
        public let style: Style
        public let showsMark: Bool
        public let warning: Bool

        public init(style: Style = .template, showsMark: Bool = true, warning: Bool = false) {
            self.style = style
            self.showsMark = showsMark
            self.warning = warning
        }

        /// How far RateCue's mark stands from the left: nothing without a warning, and the warning mark and
        /// a space with one. A whole number of points, so that the mark's bars stay sharp.
        var markOrigin: CGFloat { warning ? (warningInk.width + warningGap).rounded(.up) : 0 }

        /// In points. Zero wide where there is nothing to draw.
        public var size: NSSize {
            let width = showsMark ? markOrigin + markSize.width : warning ? warningInk.width.rounded(.up) : 0
            return NSSize(width: width, height: height)
        }

        /// Nil where there is nothing to draw. In the `template` style it is a template image, so the menu
        /// bar draws it in its own color, light or dark, and dims it with the button. In color it is an
        /// ordinary image.
        @MainActor
        public var image: NSImage? {
            guard showsMark || warning else { return nil }
            let image = NSImage(size: size, flipped: false) { _ in
                draw()
                return true
            }
            image.isTemplate = style == .template
            image.accessibilityDescription = "RateCue"
            return image
        }

        /// Draws the image in the current graphics context, in a space of `size`. In the `template` style
        /// all of it is black. Otherwise the mark has the icon's colors and the warning mark its own.
        public func draw() {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            if warning, let context = NSGraphicsContext.current?.cgContext {
                let color: NSColor = switch style {
                case .template: .black
                case let .color(darkBar): MenuBarBrand.color(warningColor(darkBar: darkBar))
                }
                // The ink starts at the left edge and is centered on the middle line, as the waveform is.
                let ink = warningInk
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: -ink.minX, y: (height - ink.height) / 2 - ink.minY)
                CTLineDraw(warningLine(color), context)
            }
            guard showsMark else { return }
            let shift = NSAffineTransform()
            shift.translateX(by: markOrigin, yBy: 0)
            shift.concat()
            drawMark(style)
        }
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
