// SPDX-License-Identifier: GPL-3.0-only
import AppKit
@testable import DamonPlatform
import DamonPolicy
import Foundation
import Testing

/// The menu bar item always carries RateCue's mark. Beside it stands the format while a track plays,
/// and the app's name when there is no format to show.
struct MenuBarBrandTests {
    private let playing = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: 96_000)
    private let confirmation = DecoderConfirmation(trackID: "catalog", rate: 96_000, depth: 24)

    @MainActor
    @Test func nothingPlayingShowsTheNameAndNoFormat() {
        let stopped = Playback(state: .stopped, trackID: nil, position: nil, file: nil, reportedRate: nil)
        let paused = Playback(state: .paused, trackID: "catalog", position: nil, file: nil, reportedRate: 96_000)
        // No playback at all is what a sample holds with Monitor Apple Music off, and with Music closed.
        for playback in [nil, stopped, paused] {
            let display = FormatDisplay(verified: Format(), playback: playback, decoder: confirmation)
            let title = display.statusBarTitle(showRate: true, showDepth: true, warning: false)
            #expect(!display.playing)
            #expect(!display.showsFormat(showRate: true, showDepth: true))
            #expect(title.string == "RateCue")
            #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
            #expect(display.statusBarTitle(showRate: true, showDepth: true, warning: true).string == "⚠ RateCue")
        }
    }

    @MainActor
    @Test func bothFieldsHiddenShowsTheNameWhileATrackPlays() {
        let display = FormatDisplay(verified: Format(), playback: playing, decoder: confirmation)
        let title = display.statusBarTitle(showRate: false, showDepth: false, warning: false)
        #expect(display.playing)
        #expect(!display.showsFormat(showRate: false, showDepth: false))
        #expect(title.string == "RateCue")
        // The name is not a reading, so it takes no color even when the format behind it is confirmed.
        #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
    }

    @MainActor
    @Test func aTrackPlayingWithNothingKnownKeepsTheDashes() {
        let unknown = Playback(state: .playing, trackID: "catalog", position: nil, file: nil, reportedRate: nil)
        let display = FormatDisplay(verified: Format(), playback: unknown)
        #expect(display.certainty == .unknown)
        #expect(display.showsFormat(showRate: true, showDepth: true))
        #expect(display.statusBarTitle(showRate: true, showDepth: true, warning: false).string == "— / —")
        #expect(display.statusBarTitle(showRate: true, showDepth: false, warning: false).string == "—")
    }

    @MainActor
    @Test func theNameCanBeDroppedToLeaveTheMarkAlone() {
        // `MenuBarBrand.idleName` is the one place that decides it. Both answers are pinned here.
        #expect(MenuBarBrand.idleName == "RateCue")
        let idle = FormatDisplay(verified: Format(), playback: nil)
        #expect(idle.statusBarTitle(showRate: true, showDepth: true, warning: false, idleName: nil).string.isEmpty)
        #expect(idle.statusBarTitle(showRate: true, showDepth: true, warning: true, idleName: nil).string == "⚠")
        let hidden = FormatDisplay(verified: Format(), playback: playing, decoder: confirmation)
        #expect(hidden.statusBarTitle(showRate: false, showDepth: false, warning: false, idleName: nil).string.isEmpty)
        // A format is shown the same either way.
        #expect(
            hidden.statusBarTitle(showRate: true, showDepth: true, warning: false, idleName: nil).string
                == "96 kHz / 24-bit"
        )
    }

    @Test func voiceOverHearsTheFormatOrWhyThereIsNone() {
        let confirmed = FormatDisplay(verified: Format(), playback: playing, decoder: confirmation)
        #expect(
            confirmed.spokenLabel(showRate: true, showDepth: true, warning: false, status: "Device matches the track format")
                == "RateCue: 96 kHz / 24-bit. Confirmed by Music's decoder."
        )
        #expect(
            confirmed.spokenLabel(showRate: true, showDepth: true, warning: true, status: "")
                == "RateCue: ⚠ 96 kHz / 24-bit. Confirmed by Music's decoder."
        )
        // Both fields hidden: the name is not read twice, and the certainty still is.
        #expect(
            confirmed.spokenLabel(showRate: false, showDepth: false, warning: false, status: "Device matches the track format")
                == "RateCue. Confirmed by Music's decoder."
        )
        let idle = FormatDisplay(verified: Format(), playback: nil)
        #expect(
            idle.spokenLabel(showRate: true, showDepth: true, warning: false, status: "Music monitoring is off")
                == "RateCue. Music monitoring is off."
        )
        #expect(
            idle.spokenLabel(showRate: true, showDepth: true, warning: false, status: "Run authorize-music.")
                == "RateCue. Run authorize-music."
        )
    }

    @MainActor
    @Test func theMarkIsATemplateOfFourBarsJoinedToATargetRing() throws {
        let mark = MenuBarBrand.mark()
        // A template image is drawn by the menu bar in its own color, and dimmed with the button.
        #expect(mark.isTemplate)
        #expect(mark.size == MenuBarBrand.markSize)
        #expect(mark.size.height <= 18)
        #expect(mark.accessibilityDescription == "RateCue")

        // Draw it four times its size and look at what is inked.
        let scale: CGFloat = 4
        let size = MenuBarBrand.markSize
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = size
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        MenuBarBrand.draw()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()

        /// The ink at a point given in the mark's own space, from the bottom left: 0 is none, 1 is full.
        func ink(_ x: CGFloat, _ y: CGFloat) -> CGFloat {
            rep.colorAt(x: Int(x * scale), y: rep.pixelsHigh - 1 - Int(y * scale))?.alphaComponent ?? -1
        }

        let middle = size.height / 2
        let bars = MenuBarBrand.bars
        #expect(bars.count == 4)
        for bar in bars {
            #expect(ink(bar.midX, middle) > 0.9)
            #expect(ink(bar.midX, bar.maxY - 1) > 0.9)
            // Rounded ends: nothing in the corner.
            #expect(ink(bar.minX + 0.05, bar.maxY - 0.05) < 0.1)
        }
        for (left, right) in zip(bars, bars.dropFirst()) {
            #expect(ink((left.maxX + right.minX) / 2, middle + 3) < 0.1)
        }
        // Nothing above or below the bars.
        #expect(ink(bars[0].midX, 0.3) < 0.1)
        #expect(ink(bars[0].midX, size.height - 0.3) < 0.1)

        let center = MenuBarBrand.ringCenter
        let lastBar = try #require(bars.last)
        // The line from the last bar to the ring, the ring, the space inside it, and the dot.
        #expect(ink((lastBar.maxX + center.x - MenuBarBrand.ringRadius) / 2, middle) > 0.9)
        #expect(ink((lastBar.maxX + center.x - MenuBarBrand.ringRadius) / 2, middle + 2) < 0.1)
        #expect(ink(center.x, center.y) > 0.9)
        #expect(ink(center.x, center.y + MenuBarBrand.ringRadius - MenuBarBrand.stroke / 2) > 0.5)
        let hollow = (MenuBarBrand.dotRadius + MenuBarBrand.ringRadius - MenuBarBrand.stroke) / 2
        #expect(ink(center.x + hollow, center.y) < 0.2)
        #expect(ink(center.x, center.y - hollow) < 0.2)
        // Ticks above, below and to the right of the ring, each clear of it, and none to the left.
        let tick = (MenuBarBrand.ringRadius + MenuBarBrand.tickGap + size.height / 2 - MenuBarBrand.inset) / 2
        #expect(ink(center.x, center.y + tick) > 0.9)
        #expect(ink(center.x, center.y - tick) > 0.9)
        #expect(ink(center.x + tick, center.y) > 0.9)
        let clear = MenuBarBrand.ringRadius + MenuBarBrand.tickGap / 2
        #expect(ink(center.x, center.y + clear) < 0.2)
        #expect(ink(center.x + clear, center.y) < 0.2)
        // The mark ends inside its image.
        #expect(center.x + size.height / 2 - MenuBarBrand.inset <= size.width)
    }

    /// The mark drawn four times its size, as a bitmap.
    private func drawn(_ style: MenuBarBrand.Style) throws -> NSBitmapImageRep {
        let scale: CGFloat = 4
        let size = MenuBarBrand.markSize
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = size
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        MenuBarBrand.draw(style)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    @Test func theMarkIsInColorOnlyWhileRateCueWatchesMusic() {
        #expect(MenuBarBrand.inColor)
        #expect(MenuBarBrand.style(monitoring: true, darkBar: true) == .color(darkBar: true))
        #expect(MenuBarBrand.style(monitoring: true, darkBar: false) == .color(darkBar: false))
        // Off: no color, so that the item dims as a whole.
        #expect(MenuBarBrand.style(monitoring: false, darkBar: true) == .template)
        #expect(MenuBarBrand.style(monitoring: false, darkBar: false) == .template)
        // The one value that turns color off everywhere.
        #expect(MenuBarBrand.style(monitoring: true, darkBar: true, inColor: false) == .template)
    }

    @MainActor
    @Test func theColoredMarkHasTheIconsColorsAndTheSameShape() throws {
        let colored = MenuBarBrand.mark(.color(darkBar: true))
        // Not a template: the menu bar would replace its colors with its own.
        #expect(!colored.isTemplate)
        #expect(colored.size == MenuBarBrand.markSize)
        #expect(MenuBarBrand.mark(.template).isTemplate)

        let scale: CGFloat = 4
        let size = MenuBarBrand.markSize
        let center = MenuBarBrand.ringCenter
        for darkBar in [true, false] {
            let colors = MenuBarBrand.colors(darkBar: darkBar)
            let rep = try drawn(.color(darkBar: darkBar))
            func pixel(_ x: CGFloat, _ y: CGFloat) -> NSColor? {
                rep.colorAt(x: Int(x * scale), y: rep.pixelsHigh - 1 - Int(y * scale))?.usingColorSpace(.sRGB)
            }
            /// How far a pixel is from a color, as the largest difference in any of red, green and blue.
            func distance(_ pixel: NSColor?, _ hex: UInt32) -> CGFloat {
                guard let pixel else { return 1 }
                let wanted = MenuBarBrand.color(hex)
                return max(
                    abs(pixel.redComponent - wanted.redComponent), abs(pixel.greenComponent - wanted.greenComponent),
                    abs(pixel.blueComponent - wanted.blueComponent)
                )
            }
            #expect(colors.bars.count == MenuBarBrand.bars.count)
            for (bar, pair) in zip(MenuBarBrand.bars, colors.bars) {
                // Each bar runs from its bottom color to its top one.
                #expect(distance(pixel(bar.midX, bar.minY + 1), pair.bottom) < 0.12)
                #expect(distance(pixel(bar.midX, bar.maxY - 1), pair.top) < 0.12)
            }
            // The line, the dot and the ticks are the target's one color.
            let lastBar = try #require(MenuBarBrand.bars.last)
            #expect(distance(pixel((lastBar.maxX + center.x - MenuBarBrand.ringRadius) / 2, center.y), colors.target) < 0.05)
            #expect(distance(pixel(center.x, center.y), colors.target) < 0.05)
            let tick = (MenuBarBrand.ringRadius + MenuBarBrand.tickGap + size.height / 2 - MenuBarBrand.inset) / 2
            #expect(distance(pixel(center.x + tick, center.y), colors.target) < 0.05)
            // The four bars differ from one another, and the first is the coolest: more blue than red.
            #expect(Set(colors.bars.map(\.top)).count == 4)
            let first = try #require(pixel(MenuBarBrand.bars[0].midX, center.y))
            #expect(first.blueComponent > first.redComponent + 0.4)
        }
        #expect(MenuBarBrand.colors(darkBar: true) != MenuBarBrand.colors(darkBar: false))

        // Same shape as the one-color mark: ink in the same places.
        let plain = try drawn(.template)
        let inColor = try drawn(.color(darkBar: true))
        var differing = 0
        for x in 0..<plain.pixelsWide {
            for y in 0..<plain.pixelsHigh {
                let one = plain.colorAt(x: x, y: y)?.alphaComponent ?? 0
                let other = inColor.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if abs(one - other) > 0.05 { differing += 1 }
            }
        }
        #expect(differing == 0)
    }
}
