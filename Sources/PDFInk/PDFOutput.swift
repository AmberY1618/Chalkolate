import Foundation
import PDFKit
import PDFInkCore

enum PDFOutput {
    enum Failure: LocalizedError {
        case original, invalid, overflow, stale
        var errorDescription: String? {
            switch self {
            case .original: return L("protect")
            case .invalid: return L("invalidPDF")
            case .overflow: return L("overflow")
            case .stale: return L("stale")
            }
        }
    }

    static func sameFile(_ a: URL, _ b: URL) -> Bool {
        let x = a.standardizedFileURL.resolvingSymlinksInPath()
        let y = b.standardizedFileURL.resolvingSymlinksInPath()
        if x.path.caseInsensitiveCompare(y.path) == .orderedSame { return true }
        guard let lhs = try? x.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
              let rhs = try? y.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier else { return false }
        return lhs.isEqual(rhs)
    }

    static func validate(_ store: StrokeStore, in document: PDFDocument) throws {
        guard document.pageCount > 0 else { throw Failure.invalid }
        for (i, items) in store.imagesByPage {
            for item in items {
                guard i == item.pageIndex, !item.bounds.isEmpty, item.pixels != nil,
                      let page = document.page(at: i),
                      page.bounds(for: .cropBox).insetBy(dx: -0.1, dy: -0.1).contains(item.bounds)
                else { throw Failure.invalid }
            }
        }
        for item in store.textsByPage.values.joined() {
            guard let page = document.page(at: item.pageIndex),
                  page.bounds(for: .cropBox).insetBy(dx: -0.1, dy: -0.1).contains(item.bounds) else {
                throw Failure.overflow
            }
        }
        guard store.strokesByPage.allSatisfy({ $0.value.isEmpty || (0..<document.pageCount).contains($0.key) })
        else { throw Failure.invalid }
    }

    static func saveTeacher(_ document: PDFDocument, store: StrokeStore,
                            to url: URL, protecting original: URL) throws {
        guard !sameFile(url, original) else { throw Failure.original }
        try teacherData(document, store: store).write(to: url, options: .atomic)
    }

    /// Only the explicit overwrite button calls this path. Recheck after
    /// serialization, just before replacing the current document.
    static func overwriteConfirmed(_ document: PDFDocument, store: StrokeStore,
                                   current: URL, expected: Date?) throws {
        let data = try teacherData(document, store: store)
        guard let expected, AutosaveManager.modification(current) == expected else { throw Failure.stale }
        try data.write(to: current, options: .atomic)
    }

    static func teacherData(_ document: PDFDocument, store: StrokeStore) throws -> Data {
        try validate(store, in: document)
        guard let base = document.dataRepresentation(), let copy = PDFDocument(data: base) else {
            throw Failure.invalid
        }
        AnnotationSerializer.apply(store: store, to: copy)
        guard let data = copy.dataRepresentation(), let check = PDFDocument(data: data),
              check.pageCount == document.pageCount else { throw Failure.invalid }
        let read = AnnotationSerializer.extract(from: check)
        for i in 0..<check.pageCount {
            guard read.images(on: i) == store.images(on: i),
                  read.strokes(onPage: i) == store.strokes(onPage: i),
                  read.texts(on: i) == store.texts(on: i) else { throw Failure.invalid }
        }
        return data
    }
}
