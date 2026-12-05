// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// What RateCue's menu bar item carries besides a format: the mark from the app icon, and the app's name
/// when there is no format to show.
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

    /// The colors of the mark, as hexadecimal sRGB: for each bar from the left its bottom and its top,
    /// and one color for the line, the ring, the dot and the ticks.
    public struct Colors: Equatable, Sendable {
        public let bars: [(bottom: UInt32, top: UInt32)]
        public let target: UInt32

        public static func == (left: Colors, right: Colors) -> Bool {
            left.target == right.target && left.bars.count == right.bars.count
                && zip(left.bars, right.bars).allSatisfy { $0.bottom == $1.bottom && $0.top == $1.top }
        }
    }

    /// On a dark menu bar, the colors are the app icon's own, read from `Branding/RateCue-Icon-1024.png`:
    /// cyan, blue, cream and orange bars, and a gold target. On a light bar the cyan and the cream would
    /// all but vanish, so each color is a darker one of the same hue. The target is gold in both sets,
    /// not the orange of an estimate: the mark's colors never change, and say nothing about the reading.
    public static func colors(darkBar: Bool) -> Colors {
        darkBar
            ? Colors(
                bars: [(0x00B6FE, 0x2CF7FE), (0x528BFE, 0x9CCFFD), (0xFEC684, 0xFDF5B9), (0xFFA419, 0xFFCE3B)],
                target: 0xFEC130
            )
            : Colors(
                bars: [(0x007FB4, 0x00A6D8), (0x2E5FD6, 0x5586EC), (0xC08A2A, 0xDDB052), (0xD98500, 0xECA010)],
                target: 0xC08F00
            )
    }

    static func color(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1
        )
    }

    /// In points. The menu bar is 22 or 24 points high.
    public static let markSize = NSSize(width: 23, height: 16)

    // The mark's measures, in points from the bottom left corner.
    static let barWidth: CGFloat = 1.5
    static let barGap: CGFloat = 1.5
    static let barCount = 4
    static let inset: CGFloat = 1
    static let stroke: CGFloat = 1.1
    static let ringRadius: CGFloat = 3.75
    static let dotRadius: CGFloat = 1.25
    static let connector: CGFloat = 1.75
    static let tickGap: CGFloat = 1

    /// Where the bars end and the connector begins.
    static var barsEnd: CGFloat { CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * barGap }

    /// The middle of the target ring.
    public static var ringCenter: NSPoint {
        NSPoint(x: barsEnd + connector + ringRadius, y: markSize.height / 2)
    }

    /// The four bars, from the left.
    public static var bars: [NSRect] {
        (0..<barCount).map {
            NSRect(
                x: CGFloat($0) * (barWidth + barGap), y: inset, width: barWidth, height: markSize.height - 2 * inset
            )
        }
    }

    /// The right half of the app icon: four bars joined to a target ring. In the `template` style it is
    /// a template image, so the menu bar draws it in its own color, light or dark, and dims it with the
    /// button. In color it is an ordinary image.
    @MainActor
    public static func mark(_ style: Style = .template) -> NSImage {
        let image = NSImage(size: markSize, flipped: false) { _ in
            draw(style)
            return true
        }
        image.isTemplate = style == .template
        image.accessibilityDescription = "RateCue"
        return image
    }

    /// Draws the mark in the current graphics context, in a space of `markSize`: in black for the
    /// `template` style, and in the icon's colors otherwise.
    public static func draw(_ style: Style = .template) {
        let colors: Colors? = switch style {
        case .template: nil
        case let .color(darkBar): Self.colors(darkBar: darkBar)
        }
        let target = colors.map { color($0.target) } ?? .black
        let center = ringCenter
        // The line from the last bar to the ring. It starts inside the bar so that no seam shows, and is
        // drawn first so that the bar covers that part of it.
        target.set()
        NSBezierPath(rect: NSRect(
            x: barsEnd - barWidth / 2, y: center.y - stroke / 2,
            width: connector + barWidth / 2 + stroke / 2, height: stroke
        )).fill()
        NSColor.black.set()
        for (index, bar) in bars.enumerated() {
            let path = NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2)
            if let colors, colors.bars.indices.contains(index),
               let gradient = NSGradient(
                   starting: color(colors.bars[index].bottom), ending: color(colors.bars[index].top)
               ) {
                // From the bottom of the bar to its top, as in the icon.
                gradient.draw(in: path, angle: 90)
            } else {
                path.fill()
            }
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
        // Ticks above, below and to the right of the ring. The bars' ends are as far out as they reach.
        let near = ringRadius + tickGap
        let far = markSize.height / 2 - inset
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
