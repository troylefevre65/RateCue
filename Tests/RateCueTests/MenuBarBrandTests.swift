// SPDX-License-Identifier: GPL-3.0-only
import AppKit
@testable import RateCuePlatform
import RateCuePolicy
import Foundation
import Testing

/// The menu bar item always carries RateCue's mark. Beside it stands the format while a track plays,
/// and the app's name when there is no format to show. A warning puts its mark to the left of RateCue's.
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
            let title = display.statusBarTitle(showRate: true, showDepth: true)
            #expect(!display.playing)
            #expect(!display.showsFormat(showRate: true, showDepth: true))
            #expect(title.string == "RateCue")
            #expect(title.attribute(.foregroundColor, at: 0, effectiveRange: nil) == nil)
            // A warning is not in the title: its mark is in the image, to the left of RateCue's mark.
            #expect(MenuBarBrand.itemText(title.string, warning: true) == "⚠ RateCue")
        }
    }

    @MainActor
    @Test func bothFieldsHiddenShowsTheNameWhileATrackPlays() {
        let display = FormatDisplay(verified: Format(), playback: playing, decoder: confirmation)
        let title = display.statusBarTitle(showRate: false, showDepth: false)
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
        #expect(display.statusBarTitle(showRate: true, showDepth: true).string == "— / —")
        #expect(display.statusBarTitle(showRate: true, showDepth: false).string == "—")
    }

    @MainActor
    @Test func theNameCanBeDroppedToLeaveTheMarkAlone() {
        // `MenuBarBrand.idleName` is the one place that decides it. Both answers are pinned here.
        #expect(MenuBarBrand.idleName == "RateCue")
        let idle = FormatDisplay(verified: Format(), playback: nil)
        #expect(idle.statusBarTitle(showRate: true, showDepth: true, idleName: nil).string.isEmpty)
        #expect(MenuBarBrand.itemText("", warning: true) == "⚠")
        #expect(MenuBarBrand.itemText("", warning: false).isEmpty)
        let hidden = FormatDisplay(verified: Format(), playback: playing, decoder: confirmation)
        #expect(hidden.statusBarTitle(showRate: false, showDepth: false, idleName: nil).string.isEmpty)
        // A format is shown the same either way.
        #expect(
            hidden.statusBarTitle(showRate: true, showDepth: true, idleName: nil).string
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

    /// The mark drawn four times its size, as a bitmap.
    private let scale: CGFloat = 4

    private func drawn(_ style: MenuBarBrand.Style, warning: Bool = false) throws -> NSBitmapImageRep {
        let size = MenuBarBrand.imageSize(warning: warning)
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = size
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        MenuBarBrand.draw(style, warning: warning)
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    /// The pixel at a point given in the mark's own space, from the bottom left.
    private func pixel(_ rep: NSBitmapImageRep, _ x: CGFloat, _ y: CGFloat) -> NSColor? {
        rep.colorAt(x: Int(x * scale), y: rep.pixelsHigh - 1 - Int(y * scale))
    }

    @Test func theWaveformHasTheShapeOfTheIcons() {
        let bars = MenuBarBrand.bars
        let heights = bars.map(\.height)
        // Eleven bars, as in the icon: they rise to one tallest bar in the middle and fall the same way.
        #expect(bars.count == 11)
        #expect(heights == heights.reversed())
        #expect(heights[5] == heights.max())
        #expect(zip(heights[..<5], heights[1...5]).allSatisfy { $0 < $1 })
        // Within a tenth of the tallest of what was measured in `Branding/RateCue-Icon-1024.png`.
        let icon: [CGFloat] = [24, 53, 94, 147, 203, 283, 207, 145, 93, 49, 24]
        for (height, measured) in zip(heights, icon) {
            #expect(abs(height / heights[5] - measured / 283) < 0.1)
        }
        // Every bar sits on the middle line, evenly spaced, and inside the image.
        let size = MenuBarBrand.markSize
        for bar in bars {
            #expect(bar.midY == size.height / 2)
            #expect(bar.minY >= 0 && bar.maxY <= size.height)
        }
        let steps = zip(bars, bars.dropFirst()).map { $1.minX - $0.minX }
        #expect(Set(steps).count == 1)
        #expect(size.height <= 18)
        // The right tick, the furthest thing to the right, ends inside the image.
        #expect(MenuBarBrand.ringCenter.x + size.height / 2 - MenuBarBrand.inset <= size.width)
    }

    @MainActor
    @Test func theMarkIsATemplateOfAWaveformJoinedToATargetRing() throws {
        let mark = MenuBarBrand.mark()
        // A template image is drawn by the menu bar in its own color, and dimmed with the button.
        #expect(mark.isTemplate)
        #expect(mark.size == MenuBarBrand.markSize)
        #expect(mark.accessibilityDescription == "RateCue")

        let rep = try drawn(.template)
        /// The ink at a point: 0 is none, 1 is full.
        func ink(_ x: CGFloat, _ y: CGFloat) -> CGFloat { pixel(rep, x, y)?.alphaComponent ?? -1 }

        let size = MenuBarBrand.markSize
        let middle = size.height / 2
        let bars = MenuBarBrand.bars
        for bar in bars {
            #expect(ink(bar.midX, middle) > 0.9)
            // Nothing above a bar's own top: the waveform is not a block.
            if bar.maxY + 1 < size.height { #expect(ink(bar.midX, bar.maxY + 0.8) < 0.1) }
        }
        // The tallest bar is inked near its ends, and its neighbor is not inked that high.
        #expect(ink(bars[5].midX, bars[5].maxY - 1) > 0.9)
        #expect(ink(bars[4].midX, bars[5].maxY - 1) < 0.1)
        for (left, right) in zip(bars, bars.dropFirst()) {
            #expect(ink((left.maxX + right.minX) / 2, middle + 3) < 0.1)
        }

        let center = MenuBarBrand.ringCenter
        let lastBar = try #require(bars.last)
        // The line from the waveform to the ring, the ring, the space inside it, and the dot.
        #expect(ink((lastBar.maxX + center.x - MenuBarBrand.ringRadius) / 2, middle) > 0.9)
        #expect(ink((lastBar.maxX + center.x - MenuBarBrand.ringRadius) / 2, middle + 2) < 0.1)
        #expect(ink(center.x, center.y) > 0.9)
        #expect(ink(center.x, center.y + MenuBarBrand.ringRadius - MenuBarBrand.stroke / 2) > 0.5)
        let hollow = (MenuBarBrand.dotRadius + MenuBarBrand.ringRadius - MenuBarBrand.stroke) / 2
        #expect(ink(center.x + hollow, center.y) < 0.2)
        #expect(ink(center.x, center.y - hollow) < 0.2)
        // Ticks above, below and to the right of the ring, each clear of it.
        let tick = (MenuBarBrand.ringRadius + MenuBarBrand.tickGap + size.height / 2 - MenuBarBrand.inset) / 2
        #expect(ink(center.x, center.y + tick) > 0.9)
        #expect(ink(center.x, center.y - tick) > 0.9)
        #expect(ink(center.x + tick, center.y) > 0.9)
        let clear = MenuBarBrand.ringRadius + MenuBarBrand.tickGap / 2
        #expect(ink(center.x, center.y + clear) < 0.2)
        #expect(ink(center.x + clear, center.y) < 0.2)
    }

    @MainActor
    @Test func aWarningLeadsTheItemToTheLeftOfTheMark() throws {
        // What `menu-status` gives as `menuTitle`: the warning mark first, as in the menu bar.
        #expect(MenuBarBrand.itemText("96 kHz / 24-bit", warning: true) == "⚠ 96 kHz / 24-bit")
        #expect(MenuBarBrand.itemText("96 kHz / 24-bit", warning: false) == "96 kHz / 24-bit")

        // Without a warning the image is the mark and nothing else.
        #expect(MenuBarBrand.markOrigin(warning: false) == 0)
        #expect(MenuBarBrand.imageSize(warning: false) == MenuBarBrand.markSize)
        #expect(MenuBarBrand.mark(.template, warning: false).size == MenuBarBrand.markSize)

        // With one it is wider by the warning mark and a space, a whole number of points, and as high.
        let origin = MenuBarBrand.markOrigin(warning: true)
        #expect(origin == origin.rounded())
        #expect(origin >= MenuBarBrand.warningInk.width + MenuBarBrand.warningGap)
        #expect(MenuBarBrand.warningInk.width > 6 && MenuBarBrand.warningInk.height > 6)
        #expect(MenuBarBrand.warningInk.height <= MenuBarBrand.height)
        let image = MenuBarBrand.mark(.template, warning: true)
        #expect(image.size == NSSize(width: origin + MenuBarBrand.markSize.width, height: MenuBarBrand.markSize.height))
        #expect(image.isTemplate)
        #expect(!MenuBarBrand.mark(.color(darkBar: true), warning: true).isTemplate)

        let plain = try drawn(.template)
        let warned = try drawn(.template, warning: true)
        func ink(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        // The warning mark is drawn at the left edge, centered on the mark's middle line.
        let inkEnd = Int((MenuBarBrand.warningInk.width * scale).rounded(.up))
        var rows: [Int] = []
        var columns: [Int] = []
        for x in 0..<inkEnd {
            for y in 0..<warned.pixelsHigh where ink(warned, x, y) > 0.5 {
                rows.append(y)
                columns.append(x)
            }
        }
        #expect(rows.count > 40)
        let top = try #require(rows.min())
        let bottom = try #require(rows.max())
        #expect(abs(CGFloat(top + bottom) / 2 - CGFloat(warned.pixelsHigh) / 2) <= scale)
        #expect(try #require(columns.min()) <= Int(scale))
        // A clear space stands between it and RateCue's mark.
        let shift = Int(origin * scale)
        for x in (inkEnd + 2)..<shift {
            for y in 0..<warned.pixelsHigh { #expect(ink(warned, x, y) < 0.1) }
        }
        // RateCue's mark is the same mark, moved to the right and not otherwise changed.
        var differing = 0
        for x in 0..<plain.pixelsWide {
            for y in 0..<plain.pixelsHigh where abs(ink(plain, x, y) - ink(warned, x + shift, y)) > 0.05 {
                differing += 1
            }
        }
        #expect(differing == 0)
    }

    @Test func theWarningMarkTakesTheMenuBarsTextColorBesideAColoredMark() throws {
        let inkEnd = Int((MenuBarBrand.warningInk.width * scale).rounded(.up))
        for (style, light) in [(MenuBarBrand.Style.color(darkBar: true), true), (.color(darkBar: false), false), (.template, false)] {
            let rep = try drawn(style, warning: true)
            var inked = 0
            for x in 0..<inkEnd {
                for y in 0..<rep.pixelsHigh {
                    guard let pixel = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), pixel.alphaComponent > 0.7 else { continue }
                    inked += 1
                    // Light on a dark bar, dark on a light one, and never one of the mark's own colors.
                    let brightness = (pixel.redComponent + pixel.greenComponent + pixel.blueComponent) / 3 / pixel.alphaComponent
                    #expect(light ? brightness > 0.9 : brightness < 0.1)
                }
            }
            #expect(inked > 40)
        }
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

        /// How far a pixel is from a color, as the largest difference in any of red, green and blue.
        func distance(_ pixel: NSColor?, _ hex: UInt32) -> CGFloat {
            guard let pixel = pixel?.usingColorSpace(.sRGB) else { return 1 }
            let wanted = MenuBarBrand.color(hex)
            return max(
                abs(pixel.redComponent - wanted.redComponent), abs(pixel.greenComponent - wanted.greenComponent),
                abs(pixel.blueComponent - wanted.blueComponent)
            )
        }
        let size = MenuBarBrand.markSize
        let center = MenuBarBrand.ringCenter
        let tallest = MenuBarBrand.bars[5]
        for darkBar in [true, false] {
            let colors = MenuBarBrand.colors(darkBar: darkBar)
            let rep = try drawn(.color(darkBar: darkBar))
            // The waveform runs from its bottom color to its top one, over the height of the mark.
            #expect(distance(pixel(rep, tallest.midX, tallest.minY + 0.6), colors.waveBottom) < 0.1)
            #expect(distance(pixel(rep, tallest.midX, tallest.maxY - 0.6), colors.waveTop) < 0.1)
            // It is the icon's cyan, or a darker cyan: far more blue than red.
            let wave = try #require(pixel(rep, tallest.midX, center.y)?.usingColorSpace(.sRGB))
            #expect(wave.blueComponent > wave.redComponent + 0.4)
            // The line, the dot and the ticks are the target's one color, which is not the waveform's.
            let lastBar = try #require(MenuBarBrand.bars.last)
            #expect(distance(pixel(rep, (lastBar.maxX + center.x - MenuBarBrand.ringRadius) / 2, center.y), colors.target) < 0.05)
            #expect(distance(pixel(rep, center.x, center.y), colors.target) < 0.05)
            let tick = (MenuBarBrand.ringRadius + MenuBarBrand.tickGap + size.height / 2 - MenuBarBrand.inset) / 2
            #expect(distance(pixel(rep, center.x + tick, center.y), colors.target) < 0.05)
            let target = try #require(pixel(rep, center.x, center.y)?.usingColorSpace(.sRGB))
            #expect(target.redComponent > target.blueComponent + 0.4)
        }
        // On a dark bar the colors are the icon's own.
        #expect(MenuBarBrand.colors(darkBar: true) == MenuBarBrand.Colors(waveBottom: 0x00D6FE, waveTop: 0x2FFAFE, target: 0xFEC130))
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
