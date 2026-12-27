// SPDX-License-Identifier: GPL-3.0-only
import AppKit
@testable import RateCuePlatform
import RateCuePolicy
import Foundation
import Testing

/// The menu bar item carries RateCue's mark, unless the listener has switched it off. Beside it stands the
/// format while a track plays, and the app's name when there is no format to show. A warning puts its mark
/// to the left of RateCue's, and a track whose level Music changes by itself has an arrow after its format.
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
            confirmed.spokenLabel(showRate: true, showDepth: true, warning: false, arrow: nil, status: "Device matches the track format")
                == "RateCue: 96 kHz / 24-bit. Confirmed by Music's decoder."
        )
        #expect(
            confirmed.spokenLabel(showRate: true, showDepth: true, warning: true, arrow: nil, status: "")
                == "RateCue: ⚠ 96 kHz / 24-bit. Confirmed by Music's decoder."
        )
        // An arrow read aloud says nothing, so what it stands for is said in words.
        #expect(
            confirmed.spokenLabel(showRate: true, showDepth: true, warning: false, arrow: .down, status: "")
                == "RateCue: 96 kHz / 24-bit. Confirmed by Music's decoder. Music turns this track down."
        )
        #expect(
            confirmed.spokenLabel(showRate: false, showDepth: false, warning: false, arrow: .up, status: "")
                == "RateCue. Confirmed by Music's decoder. Music turns this track up."
        )
        // Both at once: each is said in its place.
        #expect(
            confirmed.spokenLabel(showRate: true, showDepth: true, warning: true, arrow: .down, status: "")
                == "RateCue: ⚠ 96 kHz / 24-bit. Confirmed by Music's decoder. Music turns this track down."
        )
        // Both fields hidden: the name is not read twice, and the certainty still is.
        #expect(
            confirmed.spokenLabel(showRate: false, showDepth: false, warning: false, arrow: nil, status: "Device matches the track format")
                == "RateCue. Confirmed by Music's decoder."
        )
        let idle = FormatDisplay(verified: Format(), playback: nil)
        #expect(
            idle.spokenLabel(showRate: true, showDepth: true, warning: false, arrow: nil, status: "Music monitoring is off")
                == "RateCue. Music monitoring is off."
        )
        #expect(
            idle.spokenLabel(showRate: true, showDepth: true, warning: false, arrow: nil, status: "Run authorize-music.")
                == "RateCue. Run authorize-music."
        )
    }

    /// A picture drawn four times its size, as a bitmap.
    private let scale: CGFloat = 4

    private func drawn(_ picture: MenuBarBrand.Picture) throws -> NSBitmapImageRep {
        let size = picture.size
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.size = size
        let context = try #require(NSGraphicsContext(bitmapImageRep: rep))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        picture.draw()
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private func drawn(_ style: MenuBarBrand.Style) throws -> NSBitmapImageRep { try drawn(.init(style: style)) }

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
        let mark = try #require(MenuBarBrand.Picture().image)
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

        // Without one the image is the mark and nothing else.
        #expect(MenuBarBrand.Picture().markOrigin == 0)
        #expect(MenuBarBrand.Picture().size == MenuBarBrand.markSize)
        #expect(MenuBarBrand.Picture().image?.size == MenuBarBrand.markSize)

        // With one it is wider by the warning mark and a space, a whole number of points, and as high.
        let picture = MenuBarBrand.Picture(warning: true)
        let glyph = MenuBarBrand.warningInk
        let origin = picture.markOrigin
        #expect(origin == origin.rounded())
        #expect(origin >= glyph.width + MenuBarBrand.warningGap)
        #expect(glyph.width > 6 && glyph.height > 6)
        #expect(glyph.height <= MenuBarBrand.height)
        let image = try #require(picture.image)
        #expect(image.size == NSSize(width: origin + MenuBarBrand.markSize.width, height: MenuBarBrand.markSize.height))
        #expect(image.isTemplate)
        #expect(MenuBarBrand.Picture(style: .color(darkBar: true), warning: true).image?.isTemplate == false)

        let plain = try drawn(MenuBarBrand.Picture())
        let warned = try drawn(picture)
        func ink(_ rep: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat { rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        // The warning mark is drawn at the left edge, centered on the mark's middle line.
        let inkEnd = Int((glyph.width * scale).rounded(.up))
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

    // MARK: - The mark, switched off

    /// The owner's wish of Dec 26, 2026: the mark can be shown or not.
    @MainActor
    @Test func withTheMarkSwitchedOffTheFormatStandsAloneAndAWarningStillShows() throws {
        // Nothing is drawn, and there is no empty image that would push the format aside.
        let bare = MenuBarBrand.Picture(showsMark: false)
        #expect(bare.image == nil)
        #expect(bare.size.width == 0)
        // The warning mark is there without RateCue's, and is no wider than it has to be.
        let warned = MenuBarBrand.Picture(style: .color(darkBar: true), showsMark: false, warning: true)
        let image = try #require(warned.image)
        #expect(image.size == NSSize(width: MenuBarBrand.warningInk.width.rounded(.up), height: MenuBarBrand.height))
        #expect(!image.isTemplate)
        let alone = try drawn(warned)
        let beside = try drawn(MenuBarBrand.Picture(style: .color(darkBar: true), warning: true))
        var inked = 0
        for x in 0..<Int(MenuBarBrand.warningInk.width * scale) {
            for y in 0..<alone.pixelsHigh {
                let one = alone.colorAt(x: x, y: y)?.alphaComponent ?? 0
                #expect(abs(one - (beside.colorAt(x: x, y: y)?.alphaComponent ?? 0)) < 0.05)
                if one > 0.5 { inked += 1 }
            }
        }
        #expect(inked > 40)
    }

    @Test func theItemIsNeverEmptySoThatItsMenuCanBeOpened() {
        #expect(MenuBarBrand.showsMark(true, title: "96 kHz / 24-bit"))
        #expect(MenuBarBrand.showsMark(true, title: ""))
        #expect(!MenuBarBrand.showsMark(false, title: "96 kHz / 24-bit"))
        // With nothing playing the name stands there, and with the name dropped the mark comes back.
        #expect(!MenuBarBrand.showsMark(false, title: MenuBarBrand.idleName ?? ""))
        #expect(MenuBarBrand.showsMark(false, title: ""))
    }

    @Test func theOptionForTheMarkIsOnUnlessTurnedOffAndHasACommand() throws {
        let domain = try TestDomain()
        defer { domain.remove() }
        let store = SettingsStore(domain: domain.name)
        #expect(try store.read().showMark)
        for (value, shown) in [("off", false), ("on", true)] {
            try store.apply(try RateCueCLI.configurationEdits(["--show-mark", value], devices: { [] }))
            #expect(try store.read().showMark == shown)
            // Another option is not touched by it.
            #expect(try store.read().showSampleRate && store.read().showBitDepth)
        }
        #expect(throws: (any Error).self) {
            try RateCueCLI.configurationEdits(["--show-mark", "hidden"], devices: { [] })
        }
    }

    // MARK: - The arrow

    @MainActor
    private func title(
        _ arrow: MenuBarBrand.LevelArrow?, showRate: Bool = true, showDepth: Bool = true, darkBar: Bool = true
    ) -> NSAttributedString {
        let display = FormatDisplay(verified: Format(), playback: playing, decoder: confirmation)
        return MenuBarBrand.title(
            display.statusBarTitle(showRate: showRate, showDepth: showDepth), arrow: arrow, darkBar: darkBar
        )
    }

    /// The owner's wish of Dec 26, 2026: the arrow at the right of the rate and the depth, where RateCue
    /// Remote has it.
    @MainActor
    @Test func theArrowStandsAfterTheFormatInItsOwnColor() throws {
        #expect(title(.down).string == "96 kHz / 24-bit ↓")
        #expect(title(.up).string == "96 kHz / 24-bit ↑")
        #expect(title(nil).string == "96 kHz / 24-bit")
        #expect(title(.down, showDepth: false).string == "96 kHz ↓")
        // With both fields hidden the name stands in the format's place, and Music still turns the track down.
        #expect(title(.down, showRate: false, showDepth: false).string == "RateCue ↓")
        #expect(MenuBarBrand.title(NSAttributedString(), arrow: .down, darkBar: true).string == "↓")

        for darkBar in [true, false] {
            let text = title(.down, darkBar: darkBar)
            // The format keeps the color that says it is confirmed, and nothing of it changes for the arrow.
            var range = NSRange()
            #expect(text.attribute(.foregroundColor, at: 0, effectiveRange: &range) as? NSColor == .systemGreen)
            #expect(range == NSRange(location: 0, length: "96 kHz / 24-bit".utf16.count))
            #expect(text.attribute(.font, at: 0, effectiveRange: nil) == nil)
            let end = text.length - 1
            let color = text.attribute(.foregroundColor, at: end, effectiveRange: nil) as? NSColor
            #expect(color == MenuBarBrand.color(MenuBarBrand.arrowColor(darkBar: darkBar)))
            // As large as the text, and heavier.
            let font = try #require(text.attribute(.font, at: end, effectiveRange: nil) as? NSFont)
            #expect(font.pointSize == NSFont.menuBarFont(ofSize: 0).pointSize)
            #expect(NSFontManager.shared.weight(of: font) > NSFontManager.shared.weight(of: .menuBarFont(ofSize: 0)))
        }
        // The title is replaced only on a change, which is told by comparing it with the one before.
        #expect(title(.down).isEqual(to: title(.down)))
        #expect(!title(.down).isEqual(to: title(.up)))
        #expect(!title(.down).isEqual(to: title(.down, darkBar: false)))
    }

    /// A slider below full while a station plays: each is shown in its own place, and neither hides the other.
    @MainActor
    @Test func aWarningAndTheArrowAreShownTogether() {
        #expect(MenuBarBrand.itemText(title(.down).string, warning: true) == "⚠ 96 kHz / 24-bit ↓")
        #expect(MenuBarBrand.itemText(title(.down).string, warning: false) == "96 kHz / 24-bit ↓")
    }

    /// How far apart two colors are: the differences in red, green and blue, added up. In steps, because
    /// as one expression it is more than the compiler on GitHub's Macs works out in its time.
    private func distance(_ one: UInt32, _ other: UInt32) -> Int {
        var sum = 0
        for shift: UInt32 in [16, 8, 0] {
            let first = Int((one >> shift) & 0xFF)
            let second = Int((other >> shift) & 0xFF)
            sum += abs(first - second)
        }
        return sum
    }

    /// The listener has to tell a volume slider that is not at full from what Music does to a station,
    /// at a glance and without knowing one color from another.
    @Test func whatCanBePutRightAndWhatMusicDoesAreToldApartByShapeAndByColor() throws {
        #expect(Set(MenuBarBrand.LevelArrow.allCases.map(\.symbol) + [MenuBarBrand.warning]).count == 3)
        for darkBar in [true, false] {
            let warning = MenuBarBrand.warningColor(darkBar: darkBar)
            let level = MenuBarBrand.arrowColor(darkBar: darkBar)
            #expect(distance(warning, level) > 150)
            // Neither is a color of RateCue's mark, which says nothing about the track.
            let mark = MenuBarBrand.colors(darkBar: darkBar)
            for one in [warning, level] {
                for other in [mark.waveBottom, mark.waveTop, mark.target] { #expect(distance(one, other) > 100) }
            }
        }
    }

    @Test func theWarningMarkHasItsOwnColorBesideAColoredMarkAndTheBarsInTheTemplate() throws {
        let inkEnd = Int((MenuBarBrand.warningInk.width * scale).rounded(.up))
        for (style, wanted) in [
            (MenuBarBrand.Style.color(darkBar: true), MenuBarBrand.warningColor(darkBar: true)),
            (.color(darkBar: false), MenuBarBrand.warningColor(darkBar: false)), (.template, 0x000000)
        ] {
            let rep = try drawn(MenuBarBrand.Picture(style: style, warning: true))
            var inked = 0
            for x in 0..<inkEnd {
                for y in 0..<rep.pixelsHigh {
                    guard let pixel = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), pixel.alphaComponent > 0.95 else { continue }
                    inked += 1
                    let hex = [pixel.redComponent, pixel.greenComponent, pixel.blueComponent]
                        .reduce(UInt32(0)) { $0 << 8 | UInt32(($1 * 255).rounded()) }
                    // The bitmap's own red is not sRGB's, so a strong color comes back a little off.
                    #expect(distance(hex, wanted) < 45)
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
        let colored = try #require(MenuBarBrand.Picture(style: .color(darkBar: true)).image)
        // Not a template: the menu bar would replace its colors with its own.
        #expect(!colored.isTemplate)
        #expect(colored.size == MenuBarBrand.markSize)
        #expect(MenuBarBrand.Picture(style: .template).image?.isTemplate == true)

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
