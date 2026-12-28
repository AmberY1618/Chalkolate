import AppKit
import PDFKit
import PDFInkCore

/// Independent layer: an ink sample or a pen-up never lays out existing text.
/// The view does not participate in hit testing, even when drawing over a label.
final class TextOverlay: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let canvas = superview as? DrawingCanvasView, let view = canvas.pdfView,
              let document = view.document, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let session = canvas.session
        for page in view.visiblePages {
            let index = document.index(for: page)
            let items = canvas.store.texts(on: index)
            guard !items.isEmpty else { continue }
            let box = canvas.pageRectInView(for: page)
            guard box.intersects(dirtyRect) else { continue }
            ctx.saveGState()
            ctx.clip(to: box)
            ctx.concatenate(canvas.pageToViewTransform(for: page))
            for item in items {
                if item.id == session.selected?.id {
                    if session.editor != nil { continue }
                    if session.drag != nil { session.selected?.draw(in: ctx); continue }
                }
                item.draw(in: ctx)
            }
            ctx.restoreGState()
        }
        if session.selected != nil { canvas.drawSelection() }
    }
}

/// Keep typing undo separate from the document's single "Edit Text" operation.
final class PageTextView: NSTextView {
    private let typingUndo = UndoManager()
    override var undoManager: UndoManager? { typingUndo }
    override func cancelOperation(_ sender: Any?) {
        if hasMarkedText() { super.cancelOperation(sender) }
        else { (superview as? DrawingCanvasView)?.finishText() }
    }
}

enum TextHandle: CaseIterable {
    case corner, right, bottom

    func area(in frame: CGRect) -> CGRect {
        let x = self == .bottom ? frame.midX : frame.maxX
        let y = self == .right ? frame.midY : frame.minY
        return CGRect(x: x - 5, y: y - 5, width: 10, height: 10)
    }
}

final class TextSession {
    var selected: PageText?
    var original: PageText?
    var editor: PageTextView?
    var drag: (start: CGPoint, item: PageText)?
    var handle: TextHandle?
    var syncing = false
}

extension DrawingCanvasView: NSTextViewDelegate {
    private func rect(_ item: PageText) -> CGRect {
        guard let view = pdfView, let page = view.document?.page(at: item.pageIndex) else { return .zero }
        return convert(view.convert(item.bounds, from: page), from: view)
    }

    func updateEditorLayout() {
        guard let editor = session.editor, let item = session.selected else { return }
        let box = rect(item)
        guard box.width > 0 else { return }
        editor.frame = box
        editor.bounds = CGRect(x: 0, y: 0, width: item.width, height: item.height)
        editor.textContainer?.containerSize = CGSize(width: item.width, height: 1_000_000)
    }

    func drawSelection() {
        guard let item = session.selected else { return }
        let path = NSBezierPath(rect: rect(item).insetBy(dx: -3, dy: -3))
        NSColor.controlAccentColor.setStroke()
        path.lineWidth = 1.5
        path.stroke()
        for handle in TextHandle.allCases {
            let grip = NSBezierPath(roundedRect: handle.area(in: path.bounds), xRadius: 2, yRadius: 2)
            NSColor.controlAccentColor.setFill()
            grip.fill()
            NSColor.white.setStroke()
            grip.lineWidth = 1.25
            grip.stroke()
        }
    }

    func handle(at point: CGPoint) -> TextHandle? {
        guard let item = session.selected else { return nil }
        let frame = rect(item).insetBy(dx: -3, dy: -3)
        return TextHandle.allCases.first { $0.area(in: frame).insetBy(dx: -4, dy: -4).contains(point) }
    }

    /// Grips remain usable on the page edge and while the insertion caret is active.
    func beginResize(at point: CGPoint) -> Bool {
        guard let handle = handle(at: point), let item = session.selected,
              let page = pdfView?.document?.page(at: item.pageIndex) else { return false }
        session.handle = handle
        session.drag = (viewToPage(point, page: page), item)
        return true
    }

    func editSelectedNote(_ item: PageText) {
        toolState.tool = .text
        select(item)
        beginText(item, original: item)
    }

    private func select(_ item: PageText) {
        session.selected = item
        session.syncing = true
        toolState.fontSize = item.fontSize
        toolState.inspectTextColor(item.color)
        session.syncing = false
        textOverlay.needsDisplay = true
    }

    func updateTextStyle() {
        guard !session.syncing, var item = session.selected else { return }
        guard toolState.tool == .text else { finishText(); return }
        guard item.fontSize != toolState.fontSize || item.color != toolState.color else { return }
        item.fontSize = toolState.fontSize
        item.color = toolState.color
        if let page = pdfView?.document?.page(at: item.pageIndex) {
            item.fit(on: page.bounds(for: pdfView?.displayBox ?? .cropBox))
        }
        session.selected = item
        if let editor = session.editor {
            editor.font = item.font
            editor.textColor = item.foreground
            editor.insertionPointColor = item.foreground
            textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        } else {
            changeText(item, id: item.id, page: item.pageIndex)
        }
    }

    func textMouseDown(_ point: CGPoint, page: PDFPage, index: Int, doubleClick: Bool) {
        let wasEditing = session.editor != nil
        finishText()
        window?.makeFirstResponder(self)
        let location = viewToPage(point, page: page)
        if let hit = store.texts(on: index).reversed().first(where: {
            rect($0).insetBy(dx: -7, dy: -7).contains(point)
        }) {
            select(hit)
            if doubleClick { beginText(hit, original: hit) }
            else { session.drag = (location, hit) }
        } else if !wasEditing {
            let bounds = page.bounds(for: pdfView?.displayBox ?? .cropBox)
            let width = ceil(toolState.fontSize * 1.25)
            var item = PageText(pageIndex: index, anchor: location, rotation: page.rotation,
                                width: width, fontSize: toolState.fontSize, color: toolState.color)
            item.fit(on: bounds)
            item.automaticWidth = true
            select(item)
            beginText(item, original: nil)
        }
    }

    private func beginText(_ item: PageText, original: PageText?) {
        session.original = original
        let editor = PageTextView(frame: rect(item))
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.drawsBackground = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isVerticallyResizable = false
        editor.isHorizontallyResizable = false
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.heightTracksTextView = false
        editor.string = item.text
        editor.font = item.font
        editor.textColor = item.foreground
        editor.insertionPointColor = item.foreground
        editor.delegate = self
        session.editor = editor
        addSubview(editor)
        editor.unregisterDraggedTypes() // file drops go to the canvas, paste remains native
        updateEditorLayout()
        textOverlay.needsDisplay = true
        window?.makeFirstResponder(editor)
        editor.setSelectedRange(NSRange(location: (item.text as NSString).length, length: 0))
    }

    func textDidChange(_ notification: Notification) {
        guard let editor = session.editor, var item = session.selected else { return }
        item.text = editor.string
        if let view = pdfView, let page = view.document?.page(at: item.pageIndex) {
            item.fit(on: page.bounds(for: view.displayBox))
        }
        session.selected = item
        updateEditorLayout()
        // Keep a live snapshot for autosave, without splitting IME composition into undo steps.
        if !editor.hasMarkedText() {
            let current = store.texts(on: item.pageIndex).first { $0.id == item.id }
            if current != item && (current != nil || !item.text.isEmpty) {
                store.setText(item, id: item.id, page: item.pageIndex)
            }
        }
        textOverlay.needsDisplay = true
    }

    func dragText(to point: CGPoint) {
        guard let drag = session.drag, let view = pdfView,
              let page = view.document?.page(at: drag.item.pageIndex) else { return }
        let location = viewToPage(point, page: page)
        var item = drag.item
        let bounds = page.bounds(for: view.displayBox)
        if let handle = session.handle {
            item.automaticWidth = false
            // Work in upright, unscaled coordinates even for rotated pages.
            let upright = CGAffineTransform(rotationAngle: -CGFloat(item.rotation) * .pi / 180)
            let start = drag.start.applying(upright)
            let end = location.applying(upright)
            let origin = item.anchor.applying(upright)
            let projected = bounds.applying(upright)
            let maxHeight = origin.y - projected.minY
            if handle != .bottom {
                let minWidth = max(32, ceil(item.fontSize * 1.25))
                item.width = min(projected.maxX - origin.x, max(minWidth, item.width + end.x - start.x))
            }
            let content = item.contentHeight
            if content > maxHeight + 0.1 && item.width < drag.item.width { return }
            if handle != .right {
                let desired = min(maxHeight, drag.item.height + start.y - end.y)
                item.minimumHeight = max(desired, content)
            }
        } else {
            item.anchor.x += location.x - drag.start.x
            item.anchor.y += location.y - drag.start.y
            item.fit(on: bounds)
        }
        session.selected = item
        updateEditorLayout()
        textOverlay.needsDisplay = true
    }

    func endTextDrag() {
        guard let drag = session.drag, let item = session.selected else { return }
        session.drag = nil
        session.handle = nil
        if let editor = session.editor {
            // AppKit may move first responder to the canvas on grip mouse-down.
            window?.makeFirstResponder(editor)
            textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        } else if item != drag.item {
            changeText(item, id: item.id, page: item.pageIndex)
        }
        textOverlay.needsDisplay = true
    }

    func finishText() {
        guard session.selected != nil else { return }
        endTextDrag()
        if let editor = session.editor {
            if editor.hasMarkedText() { editor.unmarkText() }
            textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
            editor.delegate = nil
            window?.makeFirstResponder(self)
            editor.removeFromSuperview()
            session.editor = nil
            if let item = session.selected {
                let index = store.texts(on: item.pageIndex).firstIndex { $0.id == item.id }
                if item.text.isEmpty { store.setText(nil, id: item.id, page: item.pageIndex) }
                if session.original != (item.text.isEmpty ? nil : item) {
                    registerTextUndo(session.original, id: item.id, page: item.pageIndex, index: index)
                }
            }
        }
        session.original = nil
        session.selected = nil
        toolState.inspectTextColor(nil)
        textOverlay.needsDisplay = true
    }

    private func registerTextUndo(_ old: PageText?, id: UUID, page: Int, index: Int?) {
        undoManager?.registerUndo(withTarget: self) { canvas in
            canvas.finishText()
            canvas.changeText(old, id: id, page: page, index: index)
        }
        undoManager?.setActionName(L("editText"))
    }

    func changeText(_ value: PageText?, id: UUID, page: Int, index: Int? = nil) {
        let items = store.texts(on: page)
        let previous = items.firstIndex { $0.id == id }
        store.setText(value, id: id, page: page, at: index)
        registerTextUndo(previous.map { items[$0] }, id: id, page: page, index: previous)
    }

    func deleteSelection() {
        guard let item = session.selected, session.editor == nil else { return }
        finishText()
        changeText(nil, id: item.id, page: item.pageIndex)
    }
}
