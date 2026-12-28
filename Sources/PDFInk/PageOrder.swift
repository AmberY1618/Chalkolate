import PDFKit
import PDFInkCore

enum PageOrder {
    // Each destination points to its previous source index.
    static func moving(_ rows: IndexSet, before gap: Int, count: Int) -> [Int]? {
        guard let last = rows.last, last < count, (0...count).contains(gap) else { return nil }
        var order = (0..<count).filter { !rows.contains($0) }
        order.insert(contentsOf: rows, at: gap - rows.count(in: 0..<gap))
        return order.elementsEqual(0..<count) ? nil : order
    }

    static func inverse(_ order: [Int]) -> [Int] {
        var result = order
        for (i, source) in order.enumerated() { result[source] = i }
        return result
    }

    static func apply(_ order: [Int], to doc: PDFDocument, store: StrokeStore? = nil) throws {
        guard order.count == doc.pageCount, Set(order) == Set(0..<doc.pageCount) else {
            throw PDFOutput.Failure.invalid
        }
        // PDFKit exchangePage can throw an Objective-C exception on lazy page caches.
        let pages = order.compactMap { doc.page(at: $0) }
        guard pages.count == order.count else { throw PDFOutput.Failure.invalid }
        let layers = store.map { s in order.map { s.layer($0) } }
        for (i, source) in order.enumerated() {
            let page = pages[i]
            let current = doc.index(for: page)
            if current != i {
                doc.removePage(at: current)
                doc.insert(page, at: i)
            }
            if source != i, let layers { store?.setLayer(layers[i].indexed(i), at: i) }
        }
    }
}
