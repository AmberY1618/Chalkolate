import AppKit
import PDFKit
import PDFInkCore

struct ShapeDrag {
    var stroke: Stroke
    let editing: Bool
    let reverse: Bool
    var changed = false
}

extension DrawingCanvasView {
    var selectedShape: Stroke? {
        guard selection.ids.count == 1, let id = selection.ids.first else { return nil }
        return store.strokes(onPage: selection.page).first { $0.id == id && $0.shape != nil }
    }

    func beginShape(_ start: CGPoint, index: Int) {
        let sample = StrokeSample(point: start,pressure: 0.5)
        var stroke = Stroke(tool: .shape, color: toolState.color, baseWidth: toolState.shapeWidth,
                            pageIndex: index,samples: [sample,sample])
        stroke.shape = toolState.kind
        stroke.dashed = toolState.dashed
        shapeDrag = ShapeDrag(stroke: stroke, editing: false, reverse: false)
    }

    func beginHandle(_ point: CGPoint, index: Int) -> Bool {
        guard var stroke = selectedShape, stroke.pageIndex == index else { return false }
        let handles = stroke.handles
        guard let hit = handles.indices.min(by: {
            StrokeGeometry.squaredDistance(handles[$0],point) < StrokeGeometry.squaredDistance(handles[$1],point)
        }), hypot(handles[hit].x-point.x,handles[hit].y-point.y) <= 8/max(pdfView?.scaleFactor ?? 1,0.01)
        else { return false }
        stroke.samples[0].point = handles[(hit+handles.count/2) % handles.count]
        stroke.samples[1].point = handles[hit]
        shapeDrag = ShapeDrag(stroke: stroke,editing: true,reverse: handles.count == 2 && hit == 0)
        return true
    }

    func updateShape(_ point: CGPoint, shift: Bool) {
        guard var drag = shapeDrag, let kind = drag.stroke.shape,
              let page = pdfView?.document?.page(at: drag.stroke.pageIndex) else { return }
        let start = drag.stroke.samples[0].point
        drag.stroke.samples[1].point = kind.endpoint(from:start,to:viewToPage(point,page:page),
                                                     constrained:shift,in:page.bounds(for:.cropBox))
        drag.changed = true
        shapeDrag = drag
        needsDisplay = true
    }

    func finishShape() {
        guard let drag = shapeDrag else { return }
        shapeDrag = nil
        needsDisplay = true
        var stroke = drag.stroke
        let a = stroke.samples[0].point, b = stroke.samples[1].point
        guard drag.changed, hypot(a.x-b.x,a.y-b.y) > 1 else { return }
        if stroke.shape?.box == true && (abs(a.x-b.x) < 0.5 || abs(a.y-b.y) < 0.5) { return }
        if drag.reverse { stroke.samples.reverse() }
        if drag.editing { modifyShape { $0 = stroke } }
        else { performAdd(stroke,actionName:L("drawShape")) }
    }

    func modifyShape(_ change: (inout Stroke) -> Void) {
        guard var stroke = selectedShape else { return }
        let i = stroke.pageIndex
        var layer = store.layer(i)
        guard let index = layer.ink.firstIndex(where: { $0.id == stroke.id }) else { return }
        change(&stroke)
        guard layer.ink[index] != stroke else { return }
        layer.ink[index] = stroke
        replaceLayer(layer,at:i)
        selection.bounds = stroke.pageBounds
        undoManager?.setActionName(L("editShape"))
        onSelectionChange?()
        needsDisplay = true
    }

    func drawHandles(_ ctx: CGContext, page: PDFPage) {
        guard let stroke = selectedShape else { return }
        let t = pageToViewTransform(for: page)
        ctx.saveGState()
        ctx.setLineDash(phase:0,lengths:[])
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.setStrokeColor(NSColor.systemBlue.cgColor)
        for pt in stroke.handles {
            let p = CGPoint(x:pt.x+selection.delta.x,y:pt.y+selection.delta.y).applying(t)
            let r = CGRect(x:p.x-4,y:p.y-4,width:8,height:8)
            ctx.fillEllipse(in:r)
            ctx.strokeEllipse(in:r)
        }
        ctx.restoreGState()
    }
}
