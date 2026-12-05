// SPDX-License-Identifier: GPL-3.0-only
import AppKit

/// What RateCue's menu bar item carries besides a format: the mark from the app icon, and the app's name
/// when there is no format to show.
public enum MenuBarBrand {
    /// The name beside the mark when there is no format to show: Monitor Apple Music is off, nothing is
    /// playing, or both fields are hidden. Set it to `nil` to show the mark alone in those states.
    public static let idleName: String? = "RateCue"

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

    /// The right half of the app icon in one color: four bars joined to a target ring. A template image,
    /// so the menu bar draws it in its own color, light or dark, and dims it with the button.
    @MainActor
    public static func mark() -> NSImage {
        let image = NSImage(size: markSize, flipped: false) { _ in
            draw()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "RateCue"
        return image
    }

    /// Draws the mark in black in the current graphics context, in a space of `markSize`.
    public static func draw() {
        NSColor.black.set()
        for bar in bars {
            NSBezierPath(roundedRect: bar, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
        }
        let center = ringCenter
        // The line from the last bar to the ring. It starts inside the bar so that no seam shows.
        NSBezierPath(rect: NSRect(
            x: barsEnd - barWidth / 2, y: center.y - stroke / 2,
            width: connector + barWidth / 2 + stroke / 2, height: stroke
        )).fill()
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
