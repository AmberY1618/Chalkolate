import AppKit

/// Anchor is the visual top left, expressed in unscaled PDF page coordinates.
/// Rotation compensates for /Rotate so the teacher types upright.
public struct PageText: Identifiable, Equatable, Codable {
    public var id: UUID
    public var pageIndex: Int
    public var anchor: CGPoint
    public var rotation: Int
    public var width: CGFloat
    /// Nil in older documents. Text can grow beyond the requested minimum.
    // Missing on earlier notes, which must retain their layout.
    public var automaticWidth: Bool?
    public var minimumHeight: CGFloat?
    public var fontSize: CGFloat
    public var color: StrokeColor
    public var text: String

    public init(pageIndex: Int, anchor: CGPoint, rotation: Int = 0, width: CGFloat,
                fontSize: CGFloat, color: StrokeColor, text: String = "") {
        id = UUID()
        self.pageIndex = pageIndex
        self.anchor = anchor
        self.rotation = rotation
        self.width = width
        self.fontSize = fontSize
        self.color = color
        self.text = text
    }

    public var font: NSFont { .systemFont(ofSize: fontSize) }
    public var foreground: NSColor {
        NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }
    private var attributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: foreground]
    }
    private var options: NSString.DrawingOptions { [.usesLineFragmentOrigin, .usesFontLeading] }

    public var height: CGFloat { max(minimumHeight ?? 0, contentHeight) }

    public var contentHeight: CGFloat {
        let sample = text.isEmpty || text.hasSuffix("\n") ? text + " " : text
        let storage = NSTextStorage(string: sample, attributes: attributes)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: CGSize(width: width, height: 1_000_000))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)
        // Include CJK fallback descenders and PDFKit's FreeText inset.
        return ceil(max(layout.usedRect(for: container).height, fontSize * 1.3)) + ceil(fontSize * 0.35) + 2
    }
    private var localTransform: CGAffineTransform {
        CGAffineTransform(translationX: anchor.x, y: anchor.y)
            .rotated(by: CGFloat(rotation) * .pi / 180)
    }
    public var bounds: CGRect {
        let h = height
        return CGRect(x: 0, y: -h, width: width, height: h).applying(localTransform)
    }

    public mutating func fit(on page: CGRect) {
        if automaticWidth == true {
            let upright = CGAffineTransform(rotationAngle: -CGFloat(rotation) * .pi / 180)
            let available = page.applying(upright).maxX - anchor.applying(upright).x
            let measured = (text as NSString).boundingRect(
                with: CGSize(width: 1_000_000, height: 1_000_000), options: options, attributes: attributes)
            width = min(max(available, 1), max(ceil(fontSize * 1.25), ceil(measured.width) + 4))
        }
        let box = bounds
        anchor.x += min(max(box.minX, page.minX), max(page.minX, page.maxX - box.width)) - box.minX
        anchor.y += max(min(box.maxY, page.maxY), min(page.maxY, page.minY + box.height)) - box.maxY
    }

    /// The on-screen bitmap and the student PDF use the same text layout.
    public func draw(in context: CGContext) {
        context.saveGState()
        context.concatenate(localTransform)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        (text as NSString).draw(with: CGRect(x: 0, y: 0, width: width, height: height),
                                options: options, attributes: attributes, context: nil)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }
}
