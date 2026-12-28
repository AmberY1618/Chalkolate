import AppKit
import PDFKit

/// Pixels are stored once in the model. Moving and scaling change only PDF coordinates.
public struct PageImage: Codable, Equatable {
    public var id: UUID
    public var pageIndex: Int
    public var bounds: CGRect
    public let png: Data

    public init?(pixels: CGImage, page: Int, bounds: CGRect, id: UUID = UUID()) {
        guard let png = NSBitmapImageRep(cgImage: pixels).representation(using: .png, properties: [:]) else { return nil }
        self.id = id
        self.pageIndex = page
        self.bounds = bounds
        self.png = png
    }

    public var pixels: CGImage? {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public func cropped(to selection: CGRect) -> PageImage? {
        let r = bounds.intersection(selection)
        guard !r.isEmpty, let image = pixels else { return nil }
        let sx = CGFloat(image.width) / bounds.width, sy = CGFloat(image.height) / bounds.height
        // CGImage rows start at the top. PDF page coordinates start at the bottom.
        let region = CGRect(x: (r.minX - bounds.minX) * sx, y: (bounds.maxY - r.maxY) * sy,
                            width: r.width * sx, height: r.height * sy).integral
        guard let cut = image.cropping(to: region) else { return nil }
        return PageImage(pixels: cut, page: pageIndex, bounds: r, id: id)
    }

    public func draw(in ctx: CGContext) {
        if let pixels { ctx.draw(pixels, in: bounds) }
    }
}

final class ImageStamp: PDFAnnotation {
    var item: PageImage?
    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        item?.draw(in: context)
    }
}
