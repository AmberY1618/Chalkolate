import Foundation
import CryptoKit
import PDFKit
import PDFInkCore

/// An empty snapshot also has meaning: the teacher deleted the last annotation.
final class AutosaveManager {
    struct PageEdit: Codable {
        let index: Int
        let size: CGSize
        let template: String
        let inserting: Bool
        var content: Data? = nil
        var order: [Int]? = nil

        func newPage() throws -> PDFPage {
            if let content {
                guard let doc = PDFDocument(data: content), doc.pageCount == 1,
                      let page = doc.page(at: 0) else { throw PDFOutput.Failure.invalid }
                return page
            }
            guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
                  let page = WhiteboardTemplate(rawValue: template)?.makePage(size: size)
            else { throw PDFOutput.Failure.invalid }
            return page
        }

        func apply(to doc: PDFDocument) throws {
            if let order { return try PageOrder.apply(order, to: doc) }
            guard index >= 0, index <= doc.pageCount else { throw PDFOutput.Failure.invalid }
            if inserting {
                let page = try newPage()
                doc.insert(page, at: index)
            } else {
                guard doc.pageCount > 1, index < doc.pageCount else { throw PDFOutput.Failure.invalid }
                doc.removePage(at: index)
            }
        }
        var inverse: PageEdit {
            if let order {
                var result = self
                result.order = PageOrder.inverse(order)
                return result
            }
            return PageEdit(index: index, size: size, template: template, inserting: !inserting, content: content)
        }
    }

    private var edits: [PageEdit] = []
    func record(_ edit: PageEdit) { edits.append(edit) }

    struct Draft: Codable {
        var edits: [PageEdit]? = nil
        let store: StrokeStore
        let modified: Date?
        let appended: [String]
    }

    private let store: StrokeStore
    private let directory: URL?
    private var timer: Timer?
    private var destination: URL?
    private var documentURL: URL?
    private var keepPrevious = false
    private static let lastKey = "Chalk.lastUnsavedPDF"

    // The path is local to this app. Older drafts without this hint are still
    // detected when their original PDF is opened.
    static var lastUnsavedPDF: URL? {
        guard let path = UserDefaults.standard.string(forKey: lastKey),
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    static func forgetLaunchHint(for url: URL) {
        if UserDefaults.standard.string(forKey: lastKey) == url.path {
            UserDefaults.standard.removeObject(forKey: lastKey)
        }
    }
    private var lastSavedGeneration: UInt64 = 0
    private(set) var modified: Date?
    private(set) var appended: [String] = []
    var isDrawing: (() -> Bool)?
    var onFailure: ((Error) -> Void)?

    init(store: StrokeStore, directory: URL? = nil) {
        self.store = store
        self.directory = directory
    }

    deinit { timer?.invalidate() }

    private func draftURL(_ url: URL) throws -> URL {
        let dir = try directory ?? FileManager.default.url(for: .applicationSupportDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Chalk/Drafts", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let digest = SHA256.hash(data: Data(url.standardizedFileURL.path.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined().prefix(24)
        return dir.appendingPathComponent("\(name).chalk.json")
    }

    static func modification(_ url: URL) -> Date? {
        // A URL returned by a panel may cache a previous resource value.
        try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    func load(_ url: URL) throws -> Draft? {
        let path = try draftURL(url)
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        let data = try Data(contentsOf: path)
        if let draft = try? JSONDecoder().decode(Draft.self, from: data) {
            guard draft.modified == Self.modification(url) else { throw PDFOutput.Failure.stale }
            return draft
        }
        return Draft(store: try StrokeStore.load(from: data), modified: Self.modification(url), appended: [])
    }

    func begin(documentURL: URL, appended: [String] = [], edits: [PageEdit] = [], keepingDraft: Bool = false) throws {
        destination = try draftURL(documentURL)
        self.documentURL = documentURL
        keepPrevious = keepingDraft
        modified = Self.modification(documentURL)
        self.edits = edits
        self.appended = appended
        lastSavedGeneration = store.generation
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] timer in
            guard let self, self.store.generation != self.lastSavedGeneration else { return }
            if self.isDrawing?() == true {
                timer.fireDate = Date(timeIntervalSinceNow: 0.5)
                return
            }
            do { try self.saveNow() } catch { self.onFailure?(error) }
        }
    }

    func markLoaded() { lastSavedGeneration = store.generation }

    func appendPage(_ template: WhiteboardTemplate) {
        appended.append(template.rawValue)
    }

    /// Opening the original leaves the skipped draft untouched. Before a new
    /// draft or explicit save replaces it, retain a recovery copy.
    private func preserveSkippedDraft() throws {
        guard keepPrevious, let destination else { return }
        if FileManager.default.fileExists(atPath: destination.path) {
            let backup = destination.deletingPathExtension().appendingPathExtension("previous-\(UUID()).json")
            try FileManager.default.copyItem(at: destination, to: backup)
        }
        keepPrevious = false
    }

    func saveNow() throws {
        guard let destination else { throw CocoaError(.fileWriteUnknown) }
        let snapshot = Draft(edits: edits, store: store, modified: modified, appended: appended)
        try preserveSkippedDraft()
        try JSONEncoder().encode(snapshot).write(to: destination, options: .atomic)
        if directory == nil, let documentURL {
            UserDefaults.standard.set(documentURL.path, forKey: Self.lastKey)
        }
        lastSavedGeneration = store.generation
    }

    func clearDraft() throws {
        try preserveSkippedDraft()
        if directory == nil, let documentURL { Self.forgetLaunchHint(for: documentURL) }
        if let destination, FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
        lastSavedGeneration = store.generation
    }

    func hasDraft(for url: URL) throws -> Bool {
        try FileManager.default.fileExists(atPath: draftURL(url).path)
    }
}
