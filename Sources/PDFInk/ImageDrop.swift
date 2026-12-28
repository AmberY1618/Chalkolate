import AppKit
import PDFKit
import PDFInkCore
import UniformTypeIdentifiers

enum ImageDrop {
    static let bitmaps: [NSPasteboard.PasteboardType] = [.png,.tiff,.init("public.jpeg"),.init("public.heic"),.init("org.webmproject.webp")]
    static let types = PDFDrop.types + bitmaps + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    // Some browsers only provide a promised image file. Never follow a plain URL.
    private static func promise(_ board: NSPasteboard) -> NSFilePromiseReceiver? {
        guard let receivers = board.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver],
              receivers.count == 1, let receiver = receivers.first,
              receiver.fileTypes.count == 1, let type = receiver.fileTypes.first,
              UTType(type)?.conforms(to: .image) == true else { return nil }
        return receiver
    }

    static func receive(_ board: NSPasteboard, deliver: @escaping ([NSImage]) -> Bool) -> Bool {
        let images = read(board)
        if !images.isEmpty { return deliver(images) }
        guard let receiver = promise(board) else { return false }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: false) }
        catch { return false }
        receiver.receivePromisedFiles(atDestination: dir, options: [:], operationQueue: .main) { url, error in
            defer { try? fm.removeItem(at: dir) }
            guard error == nil, url.resolvingSymlinksInPath().deletingLastPathComponent().path == dir.resolvingSymlinksInPath().path,
                  let data = try? Data(contentsOf: url), let image = NSImage(data: data), image.isValid,
                  deliver([image]) else { NSSound.beep(); return }
        }
        return true
    }
    static func files(_ board: NSPasteboard) -> [URL] {
        let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        if !urls.isEmpty { return urls }
        return (board.propertyList(forType: PDFDrop.filenames) as? [String] ?? []).map { URL(fileURLWithPath: $0) }
    }
    static func accepts(_ board: NSPasteboard) -> Bool {
        let urls = files(board)
        if urls.isEmpty { return board.availableType(from: bitmaps) != nil || promise(board) != nil }
        return urls.allSatisfy { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
    }
    static func read(_ board: NSPasteboard) -> [NSImage] {
        let urls = files(board)
        if urls.isEmpty { return ClipboardImage.read(board).map { [$0] } ?? [] }
        var images = [NSImage]()
        for url in sorted(urls) {
            guard let image = ClipboardImage.decode(file: url, read: { _ in nil }) else { return [] }
            images.append(image)
        }
        return images
    }
    static func sorted(_ urls: [URL]) -> [URL] {
        urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }
    static func item(_ image: NSImage, page: Int, box: CGRect, center: CGPoint) -> PageImage? {
        guard !box.isEmpty, let pixels = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = CGFloat(pixels.width), h = CGFloat(pixels.height)
        let scale = min(box.width * 0.8 / w, box.height * 0.8 / h, image.size.width / w)
        guard scale.isFinite, scale > 0 else { return nil }
        let size = CGSize(width: w*scale, height: h*scale)
        let x = min(box.maxX-size.width, max(box.minX,center.x-size.width/2))
        let y = min(box.maxY-size.height, max(box.minY,center.y-size.height/2))
        return PageImage(pixels: pixels, page: page, bounds: CGRect(origin: CGPoint(x:x,y:y),size:size))
    }
}
