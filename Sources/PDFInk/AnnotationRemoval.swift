import AppKit
import PDFInkCore

// Defer text deletion until pen-up: a pass may enter a box before reaching
// its underline, or continue moving after the underline has disappeared.
struct EraserPass {
    var protected: [Int: Set<UUID>] = [:]
    var targets: [Int: Set<UUID>] = [:]
    var boxes: [Int: [(id: UUID, bounds: CGRect)]] = [:]
}

extension DrawingCanvasView {
    func erasePoint(_ point: CGPoint, page: Int, tolerance: CGFloat) {
        // PageText.bounds lays out text. Compute only once per page per gesture.
        if eraserPass.boxes[page] == nil {
            eraserPass.boxes[page] = store.texts(on: page).map { ($0.id, $0.bounds) }
        }
        let boxes = eraserPass.boxes[page] ?? []
        var hitInk = false
        while let ink = store.hitTest(point: point, pageIndex: page, tolerance: tolerance) {
            hitInk = true
            performRemove(strokeID: ink.id, pageIndex: page, actionName: L("eraseStroke"))
        }
        if hitInk {
            for box in boxes where box.bounds.insetBy(dx: -tolerance, dy: -tolerance).contains(point) {
                eraserPass.protected[page, default: []].insert(box.id)
            }
        } else if let box = boxes.last(where: { $0.bounds.contains(point) }) {
            eraserPass.targets[page, default: []].insert(box.id)
        }
    }

    func finishErase() {
        defer { eraserPass = EraserPass() }
        for (page, hits) in eraserPass.targets {
            let ids = hits.subtracting(eraserPass.protected[page] ?? [])
            for item in store.texts(on: page).reversed() where ids.contains(item.id) {
                changeText(nil, id: item.id, page: page)
            }
        }
    }

    func clearAnnotations(page: Int?, using manager: UndoManager? = nil) {
        finishText()
        let pages = page.map { Set([$0]) } ?? Set(store.strokesByPage.keys).union(store.textsByPage.keys)
        let affected = pages.filter { !store.strokes(onPage: $0).isEmpty || !store.texts(on: $0).isEmpty }
        guard !affected.isEmpty else { return }
        replaceAnnotations(Dictionary(uniqueKeysWithValues: affected.map { ($0, StrokeStore.Annotations()) }), using: manager ?? undoManager)
    }

    private func replaceAnnotations(_ replacement: [Int: StrokeStore.Annotations], using manager: UndoManager?) {
        finishText()
        resetPageState()
        let previous = store.replaceAnnotations(replacement)
        manager?.registerUndo(withTarget: self) { [weak manager] in $0.replaceAnnotations(previous, using: manager) }
        manager?.setActionName(L("clear"))
    }
}
