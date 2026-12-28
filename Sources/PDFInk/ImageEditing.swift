import AppKit
import PDFKit
import PDFInkCore

enum ClipboardImage {
    static func decode(file: URL?, read: (NSPasteboard.PasteboardType) -> Data?) -> NSImage? {
        // Finder can also supply a TIFF of the generic file icon.
        if let file, file.isFileURL {
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                  CGImageSourceGetCount(source) > 0
            else { return nil }
            return NSImage(contentsOf: file)
        }
        for type: NSPasteboard.PasteboardType in [.png, .init("public.jpeg"), .tiff, .init("org.webmproject.webp"), .init("public.heic")] {
            if let data = read(type), let image = NSImage(data: data), image.isValid { return image }
        }
        return nil
    }

    static func read(_ board: NSPasteboard) -> NSImage? {
        let files = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return decode(file: files?.first, read: { board.data(forType: $0) })
    }
}

struct ImageSession {
    var id: UUID?
    var page = 0
    var cropping = false
    var drag: Drag?
    struct Drag {
        let original: PageImage
        let start: CGPoint
        let anchor: CGPoint?
        var preview: CGRect
        let pixels: CGImage?
    }
}

extension DrawingCanvasView {
    var selectedImage: PageImage? {
        store.images(on: picture.page).first { $0.id == picture.id }
    }

    func pasteImage(from board: NSPasteboard) {
        guard !isDrawing, session.editor == nil, let view = pdfView, let doc = view.document,
              let page = view.currentPage, let image = ClipboardImage.read(board),
              let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { NSSound.beep(); return }
        let crop = page.bounds(for: .cropBox)
        let visible = view.convert(view.visibleRect, to: page).intersection(crop)
        let area = visible.isEmpty ? crop : visible
        let factor = min(area.width * 0.8 / CGFloat(pixels.width), area.height * 0.8 / CGFloat(pixels.height),
                         image.size.width / CGFloat(pixels.width))
        let w = CGFloat(pixels.width) * factor, h = CGFloat(pixels.height) * factor
        let frame = CGRect(x: area.midX - w/2, y: area.midY - h/2, width: w, height: h)
        let index = doc.index(for: page)
        guard factor > 0, let item = PageImage(pixels: pixels, page: index, bounds: frame) else { NSSound.beep(); return }
        insertImage(item, at: index)
    }

    func insertImage(_ item: PageImage, at index: Int) {
        finishText()
        if toolState.tool != .hand { returnTool = toolState.tool }
        toolState.tool = .hand
        window?.makeFirstResponder(self)
        changeImage(item, id: item.id, page: index)
    }

    func changeImage(_ value: PageImage?, id: UUID, page: Int, at index: Int? = nil) {
        let items = store.images(on: page)
        let position = items.firstIndex { $0.id == id }
        let old = position.map { items[$0] }
        picture = ImageSession(id: toolState.tool == .hand ? value?.id : nil, page: page)
        store.setImage(value, id: id, page: page, at: index)
        undoManager?.registerUndo(withTarget: self) { canvas in
            canvas.changeImage(old, id: id, page: page, at: position)
        }
        undoManager?.setActionName(L("editImage"))
    }

    func toggleCrop() {
        guard selectedImage != nil else { NSSound.beep(); return }
        picture.cropping.toggle()
        window?.invalidateCursorRects(for: self)
        picture.drag = nil
        needsDisplay = true
    }

    private func corners(_ r: CGRect) -> [CGPoint] {
        [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.minX, y: r.maxY),
         CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY)]
    }

    func imageDown(_ pt: CGPoint, page: PDFPage, index: Int, double: Bool) {
        window?.makeFirstResponder(self)
        let point = viewToPage(pt, page: page)
        let tolerance = 9 / max(0.01, pdfView?.scaleFactor ?? 1)
        var anchor: CGPoint?
        var hit = store.images(on: index).last { $0.bounds.contains(point) }
        if let item = selectedImage, index == picture.page, !picture.cropping,
           let grip = corners(item.bounds).first(where: { hypot($0.x-point.x, $0.y-point.y) <= tolerance }) {
            hit = item
            anchor = CGPoint(x: 2 * item.bounds.midX - grip.x, y: 2 * item.bounds.midY - grip.y)
        }
        defer { needsDisplay = true }
        guard let item = hit else { picture = ImageSession(); return }
        if item.id != picture.id { picture = ImageSession(id: item.id, page: index) }
        if double { toggleCrop(); return }
        picture.drag = .init(original: item, start: point, anchor: anchor, preview: item.bounds, pixels: item.pixels)
    }

    func imageDrag(_ pt: CGPoint) {
        guard var drag = picture.drag, let page = pdfView?.document?.page(at: picture.page) else { return }
        let p = viewToPage(pt, page: page)
        let box = page.bounds(for: .cropBox), r = drag.original.bounds
        if picture.cropping {
            drag.preview = CGRect(x: min(p.x,drag.start.x), y: min(p.y,drag.start.y),
                                  width: abs(p.x-drag.start.x), height: abs(p.y-drag.start.y)).intersection(r)
        } else if let a = drag.anchor {
            let left = a.x == r.maxX, bottom = a.y == r.maxY
            let maxScale = min((left ? a.x-box.minX : box.maxX-a.x)/r.width,
                               (bottom ? a.y-box.minY : box.maxY-a.y)/r.height)
            let scale = min(maxScale, max(min(1, 18 / max(r.width,r.height)),
                max((p.x-a.x) * (left ? -1 : 1) / r.width, (p.y-a.y) * (bottom ? -1 : 1) / r.height)))
            let w = r.width * scale, h = r.height * scale
            drag.preview = CGRect(x: left ? a.x-w : a.x, y: bottom ? a.y-h : a.y, width: w, height: h)
        } else {
            drag.preview.origin = CGPoint(x: min(box.maxX-r.width, max(box.minX,r.minX+p.x-drag.start.x)),
                                          y: min(box.maxY-r.height, max(box.minY,r.minY+p.y-drag.start.y)))
        }
        picture.drag = drag
        needsDisplay = true
    }

    func imageUp() {
        guard let drag = picture.drag else { return }
        picture.drag = nil
        needsDisplay = true
        var item = drag.original
        guard drag.preview != item.bounds else { return }
        if picture.cropping {
            guard drag.preview.width >= 2, drag.preview.height >= 2,
                  let cropped = item.cropped(to: drag.preview) else { return }
            item = cropped
        } else { item.bounds = drag.preview }
        changeImage(item, id: item.id, page: item.pageIndex)
    }

    func drawImageSelection(page: PDFPage, index: Int, context ctx: CGContext) {
        guard index == picture.page, let item = selectedImage else { return }
        let t = pageToViewTransform(for: page)
        let r = (picture.drag?.preview ?? item.bounds).applying(t)
        guard !r.isEmpty else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let color = picture.cropping ? NSColor.systemOrange : NSColor.systemBlue
        ctx.setLineWidth(2)
        ctx.setStrokeColor(color.cgColor)
        ctx.stroke(r)
        ctx.setFillColor(color.cgColor)
        for p in corners(r) { ctx.fillEllipse(in: CGRect(x: p.x-5, y: p.y-5, width: 10, height: 10)) }
        let tip = picture.cropping ? L("cropTip") : L("doubleCrop")
        (tip as NSString).draw(at: CGPoint(x: r.minX+4, y: r.maxY-21),
            withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium),
                             .foregroundColor: NSColor.white, .backgroundColor: color])
    }
}
