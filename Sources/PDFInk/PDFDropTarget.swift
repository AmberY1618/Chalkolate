import AppKit
import UniformTypeIdentifiers

/// Finder offers file URLs, sometimes alongside legacy filename lists. Do
/// not require a pasteboard content-type declaration to recognize a PDF.
enum PDFDrop {
    static let filenames = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    static let types: [NSPasteboard.PasteboardType] = [.fileURL, .URL, filenames]

    static func file(in candidates: [URL]) -> URL? {
        for url in candidates where url.isFileURL {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            if url.pathExtension.lowercased() == "pdf" { return url }
            if let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType,
               type.conforms(to: .pdf) { return url }
        }
        return nil
    }

    static func file(on board: NSPasteboard) -> URL? {
        let objects = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        if let url = file(in: objects?.compactMap { $0 as? URL } ?? []) { return url }
        let files = board.pasteboardItems?.compactMap { item in
            item.string(forType: .fileURL).flatMap(URL.init(string:))
        } ?? []
        if let url = file(in: files) { return url }
        let paths = board.propertyList(forType: filenames) as? [String] ?? []
        return file(in: paths.map { URL(fileURLWithPath: $0) })
    }
}

/// Register on the frontmost canvas as well as the empty window. PDFKit
/// and AppKit child views can otherwise consume the file drag first.
class PDFDropTarget: NSView {
    var onPDFDropped: ((URL) -> Void)?
    var onImagesDropped: (([NSImage],CGPoint) -> Bool)?
    var allowsImage: ((CGPoint) -> Bool)?
    private var hasImage = false
    private var pendingPDF: URL?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes(ImageDrop.types)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func highlight(_ active: Bool) {
        if !wantsLayer && active { wantsLayer = true }
        layer?.borderColor = NSColor.controlAccentColor.cgColor
        layer?.borderWidth = active ? 3 : 0
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard window?.attachedSheet == nil, onPDFDropped != nil else { return [] }
        pendingPDF = PDFDrop.file(on: sender.draggingPasteboard)
        hasImage = pendingPDF == nil && onImagesDropped != nil && ImageDrop.accepts(sender.draggingPasteboard)
        return draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let valid = pendingPDF != nil || (hasImage && allowsImage?(convert(sender.draggingLocation, from: nil)) == true)
        highlight(valid)
        guard valid else { return [] }
        let mask = sender.draggingSourceOperationMask
        if mask.contains(.copy) { return .copy }
        if mask.contains(.link) { return .link }
        return mask.intersection(.generic)
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        hasImage = false
        pendingPDF = nil
        highlight(false)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { !draggingUpdated(sender).isEmpty }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { draggingExited(sender) }
        if hasImage {
            let point = convert(sender.draggingLocation, from: nil)
            guard allowsImage?(point) == true else { return false }
            let canvas = self as? DrawingCanvasView
            let original = canvas?.page(at: point)?.0
            let location = original.flatMap { page in canvas?.viewToPage(point, page: page) }
            return ImageDrop.receive(sender.draggingPasteboard) { [weak self] images in
                guard let self else { return false }
                if let canvas = self as? DrawingCanvasView, let original, let location, let pdf = canvas.pdfView {
                    guard let doc = pdf.document, original.document === doc,
                          doc.index(for: original) < doc.pageCount else { return false }
                    let current = canvas.convert(pdf.convert(location, from: original), from: pdf)
                    return self.onImagesDropped?(images,current) ?? false
                }
                guard self.allowsImage?(point) == true else { return false }
                return self.onImagesDropped?(images, point) ?? false
            }
        }
        guard let url = pendingPDF, let onPDFDropped else { return false }
        // End the system drag before presenting any draft recovery alert.
        DispatchQueue.main.async { onPDFDropped(url) }
        return true
    }

    override func draggingEnded(_ sender: NSDraggingInfo) { draggingExited(sender) }
}

final class DropContainerView: PDFDropTarget {
    var showsPlaceholder = true
    override func hitTest(_ point: NSPoint) -> NSView? {
        let child = super.hitTest(point)
        if child is NSSplitView { return child }
        return showsPlaceholder && child != nil ? self : child
    }
}
