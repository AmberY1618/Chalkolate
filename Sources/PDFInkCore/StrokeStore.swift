import Foundation
import CoreGraphics

/// Model object holding all strokes, keyed by page index, in PDF page space.
/// Main-thread only. Undo/redo is wired by the app layer via the callbacks.
public final class StrokeStore: Codable {

    public private(set) var strokesByPage: [Int: [Stroke]] = [:]

    public private(set) var textsByPage: [Int: [PageText]] = [:]

    public private(set) var imagesByPage: [Int: [PageImage]] = [:]
    public func images(on page: Int) -> [PageImage] { imagesByPage[page] ?? [] }

    public func setImage(_ value: PageImage?, id: UUID, page: Int, at index: Int? = nil) {
        var items = images(on: page)
        let old = items.firstIndex { $0.id == id }
        if let old { items.remove(at: old) }
        if let value { items.insert(value, at: min(index ?? old ?? items.count, items.count)) }
        else if old == nil { return }
        imagesByPage[page] = items
        generation &+= 1
        onChange?(page)
    }

    // Undo is LIFO: edits made after insertion are undone before the blank is removed.
    public func shiftPages(at index: Int, inserting: Bool) {
        func shifted<T>(_ pages: [Int: [T]], _ key: WritableKeyPath<T, Int>) -> [Int: [T]] {
            var result = [Int: [T]]()
            for (i, items) in pages where inserting || i != index {
                let target = i < index ? i : i + (inserting ? 1 : -1)
                result[target] = items.map { value in
                    var copy = value
                    copy[keyPath: key] = target
                    return copy
                }
            }
            return result
        }
        strokesByPage = shifted(strokesByPage, \.pageIndex)
        textsByPage = shifted(textsByPage, \.pageIndex)
        imagesByPage = shifted(imagesByPage, \.pageIndex)
        textGeneration &+= 1
        didAppendPage(index)
    }

    public func texts(on page: Int) -> [PageText] { textsByPage[page] ?? [] }

    /// Replace in place to preserve stacking order. A nil value is a deletion.
    public func setText(_ value: PageText?, id: UUID, page: Int, at index: Int? = nil) {
        var items = texts(on: page)
        let old = items.firstIndex { $0.id == id }
        if let old { items.remove(at: old) }
        if let value {
            items.insert(value, at: min(index ?? old ?? items.count, items.count))
        } else if old == nil { return }
        textsByPage[page] = items
        textGeneration &+= 1
        generation &+= 1
        onChange?(page)
    }

    /// Bumped on every mutation; cheap change detection for autosave.
    public private(set) var generation: UInt64 = 0

    /// Allows the canvas to bypass ink-cache invalidation for text-only mutations.
    public private(set) var textGeneration: UInt64 = 0

    /// Called after any mutation (add/remove/restore) with the affected page index.
    public var onChange: ((Int) -> Void)?

    public init() {}

    enum CodingKeys: String, CodingKey {
        case strokesByPage, textsByPage, imagesByPage
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        imagesByPage = try c.decodeIfPresent([Int: [PageImage]].self, forKey: .imagesByPage) ?? [:]
        textsByPage = try c.decodeIfPresent([Int: [PageText]].self, forKey: .textsByPage) ?? [:]
        // JSON dictionary keys are strings; store as [String: [Stroke]] on disk.
        let raw = try c.decode([String: [Stroke]].self, forKey: .strokesByPage)
        strokesByPage = Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in
            Int(k).map { ($0, v) }
        })
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(imagesByPage, forKey: .imagesByPage)
        try c.encode(textsByPage, forKey: .textsByPage)
        let raw = Dictionary(uniqueKeysWithValues: strokesByPage.map { (String($0.key), $0.value) })
        try c.encode(raw, forKey: .strokesByPage)
    }

    // MARK: - Queries

    public func strokes(onPage pageIndex: Int) -> [Stroke] {
        strokesByPage[pageIndex] ?? []
    }

    public var allStrokes: [Stroke] {
        strokesByPage.values.flatMap { $0 }
    }

    public var isEmpty: Bool {
        imagesByPage.values.allSatisfy(\.isEmpty) && textsByPage.values.allSatisfy(\.isEmpty) && strokesByPage.values.allSatisfy(\.isEmpty)
    }

    /// Topmost stroke on a page within `tolerance` (page points) of `point`, if any.
    public func hitTest(point: CGPoint, pageIndex: Int, tolerance: CGFloat) -> Stroke? {
        for stroke in strokes(onPage: pageIndex).reversed() {
            guard stroke.pageBounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { continue }
            if StrokeGeometry.stroke(stroke, contains: point, tolerance: tolerance) {
                return stroke
            }
        }
        return nil
    }

    // MARK: - Mutations

    public func add(_ stroke: Stroke) {
        strokesByPage[stroke.pageIndex, default: []].append(stroke)
        generation &+= 1
        onChange?(stroke.pageIndex)
    }

    @discardableResult
    public func remove(id: UUID, pageIndex: Int) -> Stroke? {
        guard var pageStrokes = strokesByPage[pageIndex],
              let idx = pageStrokes.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = pageStrokes.remove(at: idx)
        strokesByPage[pageIndex] = pageStrokes
        generation &+= 1
        onChange?(pageIndex)
        return removed
    }

    /// Reinserts a stroke removed by the eraser, preserving its z-order position.
    public func insert(_ stroke: Stroke, at index: Int) {
        var pageStrokes = strokesByPage[stroke.pageIndex] ?? []
        let clamped = min(max(index, 0), pageStrokes.count)
        pageStrokes.insert(stroke, at: clamped)
        strokesByPage[stroke.pageIndex] = pageStrokes
        generation &+= 1
        onChange?(stroke.pageIndex)
    }

    public func index(of id: UUID, pageIndex: Int) -> Int? {
        strokesByPage[pageIndex]?.firstIndex(where: { $0.id == id })
    }

    public func didAppendPage(_ index: Int) {
        generation &+= 1
        onChange?(index)
    }

    public func removeAll() {
        let pages = Set(strokesByPage.keys).union(textsByPage.keys).union(imagesByPage.keys)
        imagesByPage = [:]
        textsByPage = [:]
        textGeneration &+= 1
        strokesByPage = [:]
        generation &+= 1
        pages.forEach { onChange?($0) }
    }

    // MARK: - Persistence helpers

    public func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    public static func load(from data: Data) throws -> StrokeStore {
        try JSONDecoder().decode(StrokeStore.self, from: data)
    }
}

extension StrokeStore {
    // Deliberately exclude images. Keep original ordering for single-step undo.
    public struct Annotations {
        var strokes: [Stroke] = []
        var texts: [PageText] = []
        public init() {}
    }

    public func replaceAnnotations(_ changes: [Int: Annotations]) -> [Int: Annotations] {
        var old = [Int: Annotations]()
        for (page, replacement) in changes {
            var original = Annotations()
            original.strokes = strokesByPage.updateValue(replacement.strokes, forKey: page) ?? []
            original.texts = textsByPage.updateValue(replacement.texts, forKey: page) ?? []
            old[page] = original
        }
        generation &+= 1
        textGeneration &+= 1
        for page in changes.keys { onChange?(page) }
        return old
    }
}

extension StrokeStore {
    public struct Layer: Equatable {
        public var ink: [Stroke] = []
        public var notes: [PageText] = []
        public var pictures: [PageImage] = []
        public init() {}

        public func indexed(_ page: Int, freshIDs: Bool = false) -> Self {
            var copy = self
            for i in copy.ink.indices {
                copy.ink[i].pageIndex = page
                if freshIDs { copy.ink[i].id = UUID() }
            }
            for i in copy.notes.indices {
                copy.notes[i].pageIndex = page
                if freshIDs { copy.notes[i].id = UUID() }
            }
            for i in copy.pictures.indices {
                copy.pictures[i].pageIndex = page
                if freshIDs { copy.pictures[i].id = UUID() }
            }
            return copy
        }
    }

    public func layer(_ page: Int) -> Layer {
        var layer = Layer()
        layer.ink = strokes(onPage: page)
        layer.notes = texts(on: page)
        layer.pictures = images(on: page)
        return layer
    }

    public func setLayer(_ layer: Layer, at page: Int) {
        strokesByPage[page] = layer.ink
        textsByPage[page] = layer.notes
        imagesByPage[page] = layer.pictures
        generation &+= 1
        textGeneration &+= 1
        onChange?(page)
    }
}
