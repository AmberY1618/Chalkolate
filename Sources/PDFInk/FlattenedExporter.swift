import Foundation
import PDFKit
import PDFInkCore

enum FlattenedExporter {
    /// Render to a temporary sibling so a failed export never truncates an existing file.
    static func export(document: PDFDocument, store: StrokeStore, to url: URL) throws {
        try PDFOutput.validate(store, in: document)
        let tmp = url.deletingLastPathComponent().appendingPathComponent(".chalk-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let ctx = CGContext(tmp as CFURL, mediaBox: nil, nil) else { throw PDFOutput.Failure.invalid }
        for i in 0..<document.pageCount {
            guard let page = document.page(at: i) else { throw PDFOutput.Failure.invalid }
            let crop = page.bounds(for: .cropBox)
            let transform = page.transform(for: .cropBox)
            let mapped = crop.applying(transform)
            var box = CGRect(origin: .zero, size: mapped.size)
            let data = Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            ctx.beginPDFPage([kCGPDFContextMediaBox as String: data] as CFDictionary)
            ctx.translateBy(x: -mapped.minX, y: -mapped.minY)
            ctx.saveGState()
            page.draw(with: .cropBox, to: ctx)
            ctx.restoreGState()
            ctx.concatenate(transform)
            store.layer(i).drawAnnotations(in: ctx)
            ctx.endPDFPage()
        }
        ctx.closePDF()
        guard let check = PDFDocument(url: tmp), check.pageCount == document.pageCount else {
            throw PDFOutput.Failure.invalid
        }
        try Data(contentsOf: tmp, options: .mappedIfSafe).write(to: url, options: .atomic)
    }
}

extension StrokeStore.Layer {
    func drawAnnotations(in ctx: CGContext) {
        for image in pictures { image.draw(in: ctx) }
        for stroke in ink { StrokeRenderer.draw(stroke, in: ctx) }
        for text in notes { text.draw(in: ctx) }
    }
}
