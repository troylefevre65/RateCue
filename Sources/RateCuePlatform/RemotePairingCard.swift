// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import CoreImage

/// What RateCue shows while the helper has a pairing open: the QR code a phone or a tablet reads with its
/// camera, the digits that can be typed instead, the check number for an older app, and how the pairing stands.
@MainActor
public final class RemotePairingCard {
    public static let width: CGFloat = 380
    /// Some 5 cm of code on a MacBook's display. The main camera of a large new phone is sharp only from
    /// some 20 to 24 cm on, and a smaller code is hard for it to read from there.
    public static let codeSide: CGFloat = 320

    public let view: NSView
    private let stack: NSStackView
    private let status: NSTextField
    private let check: String

    public init(_ pairing: RemoteHelper.Pairing) {
        // A helper up to 0.3.16 has the code alone.
        let those = pairing.digits == nil ? "this code" : "these digits"
        var rows: [NSView] = []
        if let link = pairing.link, let code = Self.qrCode(for: link, side: Self.codeSide) {
            rows.append(Self.text("In the app on a phone or a tablet, read this with the camera:"))
            let picture = NSImageView(image: code)
            picture.imageScaling = .scaleNone
            picture.setAccessibilityLabel("The QR code for this pairing")
            picture.widthAnchor.constraint(equalToConstant: Self.codeSide).isActive = true
            picture.heightAnchor.constraint(equalToConstant: Self.codeSide).isActive = true
            rows.append(picture)
            rows.append(Self.text("Or type \(those) in the app, as on an Apple TV:"))
        } else {
            rows.append(Self.text("This Mac has no address on a home network, so there is no QR code to read."))
            rows.append(Self.text("Type \(those) in the app:"))
        }
        rows.append(Self.digits(Self.spaced(pairing.digits ?? pairing.code)))
        rows.append(Self.text(pairing.digits == nil
            ? "A remote that pairs by the typed code shows a check number. It must read: \(pairing.check)"
            : "An app that takes only the first six then shows a check number. It must read: \(pairing.check)"))
        status = Self.text(Self.waiting(seconds: pairing.seconds))
        status.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
        rows.append(status)
        check = pairing.check
        stack = Self.page(rows)
        view = stack
    }

    /// `rows` under one another, as wide as the window is from its first sentence to its last.
    static func page(_ rows: [NSView]) -> NSStackView {
        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 12, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        return stack
    }

    /// Says how the pairing ended, and takes the code away, which nobody can use any more.
    ///
    /// When a remote paired, the check number stays, as the one number there is. A remote that paired
    /// by the code alone asks for it now, and keeps the pairing only when the person there says that the
    /// two are the same. Beside the code, which has six digits too, it was the smaller one. One that took
    /// all twelve digits asks for nothing.
    public func show(_ event: RemoteHelper.PairingEvent) {
        guard let text = Self.statusText(for: event) else { return }
        status.stringValue = text
        for row in stack.arrangedSubviews where row !== status { row.removeFromSuperview() }
        guard case .paired = event else { return }
        stack.addArrangedSubview(Self.text(
            "If the remote now asks for a check number, confirm there that it is this one:"
        ))
        stack.addArrangedSubview(Self.digits(check))
    }

    public var statusText: String { status.stringValue }

    public static func waiting(seconds: Int) -> String {
        let minutes = max(1, Int((Double(seconds) / 60).rounded()))
        return "Waiting for a remote. The pairing stays open for \(minutes == 1 ? "a minute" : "\(minutes) minutes")."
    }

    /// The line for an event that ends a pairing. Nil for the one that opens it.
    public static func statusText(for event: RemoteHelper.PairingEvent) -> String? {
        switch event {
        case .opened: nil
        case let .paired(_, name): "Paired with \(name.isEmpty ? "a remote" : name)."
        case .closed: "The pairing closed with no remote paired."
        case let .failed(problem): problem
        }
    }

    /// The digits in groups of three, as a person reads them out.
    static func spaced(_ digits: String) -> String {
        let all = Array(digits)
        guard all.count.isMultiple(of: 3) else { return digits }
        return stride(from: 0, to: all.count, by: 3).map { String(all[$0..<($0 + 3)]) }.joined(separator: " ")
    }

    /// A number for a person to copy or to compare.
    private static func digits(_ number: String) -> NSTextField {
        let field = text(number)
        field.font = .monospacedDigitSystemFont(ofSize: 28, weight: .semibold)
        field.isSelectable = true
        return field
    }

    static func text(_ string: String) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: string)
        field.alignment = .center
        field.preferredMaxLayoutWidth = width - 32
        return field
    }

    /// `text` as a QR code: black on white, `side` points square, with the quiet margin a camera
    /// needs around it. Nil when no code can be made for the text.
    public static func qrCode(for text: String, side: CGFloat) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let modules = filter.outputImage, !modules.extent.isEmpty,
              let code = CIContext().createCGImage(modules, from: modules.extent) else { return nil }
        // Twice the points, for a display that draws two pixels to the point. The filter's picture has
        // one pixel to the module, and each is drawn as a whole number of pixels with nothing smoothed.
        let pixels = Int(side * 2)
        let margin = 4
        let scale = pixels / (code.width + 2 * margin)
        guard scale >= 1, let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        context.interpolationQuality = .none
        let drawn = code.width * scale
        let origin = (pixels - drawn) / 2
        context.draw(code, in: CGRect(x: origin, y: origin, width: drawn, height: drawn))
        guard let image = context.makeImage() else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: side, height: side))
    }
}
