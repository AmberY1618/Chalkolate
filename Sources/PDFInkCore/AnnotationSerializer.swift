import Foundation
import PDFKit

/// Bridges the stroke model to PDFKit ink annotations so annotations are
/// visible in other readers (Preview, Acrobat).
public enum AnnotationSerializer {

    /// Title tag identifying annotations written by PDFInk, so re-saves can
    /// replace earlier ones instead of stacking duplicates.
    public static let annotationTitle = "Chalkolate"

    /// Key under which the original stroke JSON is stashed for round-tripping.
    public static let strokePayloadKey = "/PDFInkStroke"

    // MARK: - Stroke → PDFAnnotation

    public static func annotation(for stroke: Stroke) -> PDFAnnotation {
        let bounds = stroke.pageBounds
        let annotation = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        annotation.userName = annotationTitle

        // PDFAnnotation paths are relative to the annotation's bounds origin.
        let path = NSBezierPath()
        let cgPath = stroke.shapePath ?? StrokeGeometry.smoothedPath(stroke.samples)
        var transform = CGAffineTransform(translationX: -bounds.origin.x, y: -bounds.origin.y)
        if let shifted = cgPath.copy(using: &transform) {
            if #available(macOS 14, *) { path.append(NSBezierPath(cgPath: shifted)) }
            else { appendLegacy(shifted, to: path) }
        }
        annotation.add(path)

        // Alpha goes into the color itself: PDFKit writes it as /CA on save,
        // and unlike a manually-set /CA key it also honors it when rendering.
        let alpha: CGFloat = stroke.tool == .highlighter ? 0.4 : stroke.color.alpha
        annotation.color = NSColor(calibratedRed: stroke.color.red,
                                   green: stroke.color.green,
                                   blue: stroke.color.blue,
                                   alpha: alpha)
        annotation.contents = nil

        let border = PDFBorder()
        border.lineWidth = averageWidth(of: stroke)
        annotation.border = border

        if stroke.tool == .highlighter {
            annotation.setValue("Multiply", forAnnotationKey: PDFAnnotationKey(rawValue: "/BM"))
        }

        // Stash full-fidelity stroke JSON (pressure per sample) for round-tripping.
        if let payload = try? JSONEncoder().encode(stroke) {
            annotation.setValue(payload.base64EncodedString(),
                                forAnnotationKey: PDFAnnotationKey(rawValue: strokePayloadKey))
        }
        return annotation
    }

    // Ventura lacks NSBezierPath.init(cgPath:). Preserve every subpath and curve.
    public static func appendLegacy(_ source: CGPath, to path: NSBezierPath) {
        var last = CGPoint.zero, start = CGPoint.zero
        source.applyWithBlock { ptr in
            let e = ptr.pointee, p = e.points
            switch e.type {
            case .moveToPoint:
                start = p[0]; last = start
                path.move(to: start)
            case .addLineToPoint:
                last = p[0]; path.line(to: last)
            case .addCurveToPoint:
                path.curve(to: p[2], controlPoint1: p[0], controlPoint2: p[1])
                last = p[2]
            case .addQuadCurveToPoint:
                func cubic(_ a: CGPoint) -> CGPoint {
                    CGPoint(x: (a.x+2*p[0].x)/3, y: (a.y+2*p[0].y)/3)
                }
                path.curve(to: p[1], controlPoint1: cubic(last), controlPoint2: cubic(p[1]))
                last = p[1]
            case .closeSubpath:
                last = start; path.close()
            @unknown default: break
            }
        }
    }

    public static func averageWidth(of stroke: Stroke) -> CGFloat {
        guard !stroke.samples.isEmpty else {
            return StrokeGeometry.width(forPressure: 0.5, baseWidth: stroke.baseWidth, tool: stroke.tool)
        }
        let total = stroke.samples.reduce(CGFloat(0)) {
            $0 + StrokeGeometry.width(forPressure: $1.pressure, baseWidth: stroke.baseWidth, tool: stroke.tool)
        }
        return total / CGFloat(stroke.samples.count)
    }

    private static let imageKey = PDFAnnotationKey(rawValue: "/ChalkImage")

    static func annotation(for image: PageImage) -> PDFAnnotation {
        let stamp = ImageStamp(bounds: image.bounds, forType: .stamp, withProperties: nil)
        stamp.item = image
        stamp.userName = annotationTitle
        if let data = try? JSONEncoder().encode(image) {
            stamp.setValue(data.base64EncodedString(), forAnnotationKey: imageKey)
        }
        return stamp
    }

    private static let textKey = PDFAnnotationKey(rawValue: "/ChalkText")

    public static func annotation(for item: PageText) -> PDFAnnotation {
        let note = PDFAnnotation(bounds: item.bounds, forType: .freeText, withProperties: nil)
        note.userName = annotationTitle
        note.color = .clear
        let border = PDFBorder()
        border.lineWidth = 0
        note.border = border
        note.font = item.font
        note.fontColor = item.foreground
        note.alignment = .left
        note.contents = item.text
        if item.rotation != 0 {
            note.setValue(item.rotation, forAnnotationKey: PDFAnnotationKey(rawValue: "/Rotate"))
        }
        if let data = try? JSONEncoder().encode(item) {
            note.setValue(data.base64EncodedString(), forAnnotationKey: textKey)
        }
        return note
    }

    private static func payload<T: Decodable>(_ note: PDFAnnotation, _ key: PDFAnnotationKey) -> T? {
        guard let str = note.value(forAnnotationKey: key) as? String,
              let data = Data(base64Encoded: str) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Only take ownership of annotations whose payload actually decoded.
    /// Foreign notes and damaged metadata stay in the PDF, even with a matching author.
    public static func extract(from document: PDFDocument, removing: Bool = false) -> StrokeStore {
        let store = StrokeStore()
        let inkKey = PDFAnnotationKey(rawValue: strokePayloadKey)
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for note in page.annotations {
                if (note.userName == annotationTitle || note.userName == "PDFInk"), var stroke: Stroke = payload(note, inkKey) {
                    stroke.pageIndex = i
                    store.add(stroke)
                } else if (note.userName == annotationTitle || note.userName == "Chalk"), var item: PageText = payload(note, textKey),
                          item.width > 0, item.fontSize > 0, item.fontSize <= 512 {
                    item.pageIndex = i
                    store.setText(item, id: item.id, page: i)
                } else if (note.userName == annotationTitle || note.userName == "Chalk"), var image: PageImage = payload(note, imageKey),
                          !image.bounds.isEmpty, image.pixels != nil {
                    image.pageIndex = i
                    store.setImage(image, id: image.id, page: i)
                } else { continue }
                if removing { page.removeAnnotation(note) }
            }
        }
        return store
    }

    public static func apply(store: StrokeStore, to document: PDFDocument) {
        _ = extract(from: document, removing: true)
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { continue }
            for image in store.images(on: i) { page.addAnnotation(annotation(for: image)) }
            for stroke in store.strokes(onPage: i) { page.addAnnotation(annotation(for: stroke)) }
            for item in store.texts(on: i) { page.addAnnotation(annotation(for: item)) }
        }
    }

    public static func extractStrokes(from document: PDFDocument) -> [Stroke] {
        let store = extract(from: document)
        return (0..<document.pageCount).flatMap { store.strokes(onPage: $0) }
    }
}
