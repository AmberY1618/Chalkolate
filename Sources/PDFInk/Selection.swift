import AppKit
import PDFKit
import PDFInkCore

extension StrokeStore.Layer {
    func touching(_ rect: CGRect) -> Set<UUID> {
        var result = Set(notes.filter { $0.bounds.intersects(rect) }.map(\.id))
        result.formUnion(pictures.filter { $0.bounds.intersects(rect) }.map(\.id))
        let target = CGPath(rect: rect, transform: nil)
        for line in ink where !line.samples.isEmpty {
            let path = line.shapePath ?? StrokeGeometry.smoothedPath(line.samples)
            let w = StrokeGeometry.width(forPressure: 1, baseWidth: line.baseWidth, tool: line.tool)
            guard path.boundingBoxOfPath.insetBy(dx: -w, dy: -w).intersects(rect) else { continue }
            if line.samples.count == 1 || path.copy(strokingWithWidth: w, lineCap: .round,
                lineJoin: .round, miterLimit: 1).intersects(target) { result.insert(line.id) }
        }
        return result
    }

    func extent(_ ids: Set<UUID>) -> CGRect {
        var box = CGRect.null
        for line in ink where ids.contains(line.id) { box = box.union(line.pageBounds) }
        for item in notes where ids.contains(item.id) { box = box.union(item.bounds) }
        for image in pictures where ids.contains(image.id) { box = box.union(image.bounds) }
        return box
    }

    mutating func translate(_ ids: Set<UUID>, by delta: CGPoint) {
        let move = CGAffineTransform(translationX: delta.x, y: delta.y)
        for i in ink.indices where ids.contains(ink[i].id) {
            var samples = ink[i].samples
            for s in samples.indices { samples[s].point = samples[s].point.applying(move) }
            ink[i].samples = samples
        }
        for i in notes.indices where ids.contains(notes[i].id) { notes[i].anchor = notes[i].anchor.applying(move) }
        for i in pictures.indices where ids.contains(pictures[i].id) { pictures[i].bounds = pictures[i].bounds.applying(move) }
    }
}

struct ElementSelection {
    var page = -1
    var ids = Set<UUID>()
    var start: CGPoint?
    var marquee: CGRect?
    var delta = CGPoint.zero
    var bounds = CGRect.null
}

extension DrawingCanvasView {
    func selectionDown(_ point: CGPoint, page: PDFPage, index: Int, event: NSEvent) {
        let p = viewToPage(point, page: page)
        if event.modifierFlags.intersection([.shift,.command]).isEmpty,
           beginHandle(p, index: index) { return }
        let layer = store.layer(index)
        if selection.page != index { selection = ElementSelection(page: index) }
        let hit = layer.notes.last { $0.bounds.contains(p) }?.id ??
            store.hitTest(point: p, pageIndex: index, tolerance: 5 / max(pdfView?.scaleFactor ?? 1,0.01))?.id ??
            layer.pictures.last { $0.bounds.contains(p) }?.id
        let modify = !event.modifierFlags.intersection([.shift,.command]).isEmpty
        defer { needsDisplay = true }
        if !modify, event.clickCount == 2, let id = hit {
            if layer.notes.contains(where: { $0.id == id }) {
                toolState.tool = .text
                textMouseDown(point, page: page, index: index, doubleClick: true)
                return
            }
            if layer.pictures.contains(where: { $0.id == id }) {
                toolState.tool = .hand
                imageDown(point, page: page, index: index, double: true)
                return
            }
        }
        selection.start = p
        if let id = hit {
            if modify {
                if event.modifierFlags.contains(.command), selection.ids.contains(id) { selection.ids.remove(id) }
                else { selection.ids.insert(id) }
            } else if !selection.ids.contains(id) { selection.ids = [id] }
        } else if modify || !selection.bounds.contains(p) {
            if !modify { selection.ids = [] }
            selection.marquee = CGRect(origin: p, size: .zero)
        }
        selection.bounds = layer.extent(selection.ids)
    }

    func selectionDrag(_ point: CGPoint) {
        guard let start = selection.start, let page = pdfView?.document?.page(at: selection.page) else { return }
        let p = viewToPage(point, page: page)
        let area = page.bounds(for: .cropBox)
        if selection.marquee != nil {
            selection.marquee = CGRect(x: min(start.x,p.x), y: min(start.y,p.y),
                                       width: abs(p.x-start.x), height: abs(p.y-start.y)).intersection(area)
        } else if !selection.ids.isEmpty {
            let r = selection.bounds
            selection.delta.x = min(max(0,area.maxX-r.maxX), max(min(0,area.minX-r.minX),p.x-start.x))
            selection.delta.y = min(max(0,area.maxY-r.maxY), max(min(0,area.minY-r.minY),p.y-start.y))
        }
        needsDisplay = true
    }

    func selectionUp() {
        let i = selection.page
        var layer = store.layer(i)
        if let box = selection.marquee, !box.isEmpty {
            selection.ids.formUnion(layer.touching(box))
        } else if selection.delta != .zero {
            layer.translate(selection.ids, by: selection.delta)
            replaceLayer(layer, at: i)
        }
        selection = ElementSelection(page: i, ids: selection.ids, bounds: layer.extent(selection.ids))
        needsDisplay = true
    }

    func deleteElements() {
        let i = selection.page
        var layer = store.layer(i)
        layer.ink.removeAll { selection.ids.contains($0.id) }
        layer.notes.removeAll { selection.ids.contains($0.id) }
        layer.pictures.removeAll { selection.ids.contains($0.id) }
        selection = ElementSelection()
        replaceLayer(layer, at: i)
    }

    func replaceLayer(_ layer: StrokeStore.Layer, at i: Int) {
        let old = store.layer(i)
        store.setLayer(layer, at: i)
        invalidateAllCaches()
        undoManager?.registerUndo(withTarget: self) { view in
            view.selection = ElementSelection()
            view.replaceLayer(old, at: i)
        }
    }

    func drawSelectionBox(_ ctx: CGContext, page: PDFPage) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let t = pageToViewTransform(for: page)
        ctx.setStrokeColor(NSColor.systemBlue.cgColor)
        ctx.setLineDash(phase: 0, lengths: [5,3])
        if !selection.bounds.isNull {
            ctx.stroke(selection.bounds.offsetBy(dx: selection.delta.x,dy: selection.delta.y).applying(t))
        }
        if let box = selection.marquee, !box.isEmpty {
            ctx.setFillColor(NSColor.systemBlue.withAlphaComponent(0.13).cgColor)
            ctx.fill(box.applying(t))
            ctx.stroke(box.applying(t))
        }
    }
}
