import AppKit
import PDFKit
import PDFInkCore

enum PageNavigation {
    static func readingPage(in view: PDFView) -> PDFPage? {
        guard let document = view.document, document.pageCount > 0 else { return nil }
        if let page = view.currentPage, page.document === document,
           view.convert(page.bounds(for: view.displayBox), from: page).intersects(view.bounds) {
            return page
        }
        return view.page(for: CGPoint(x: view.bounds.midX, y: view.bounds.midY), nearest: true)
    }

    static func position(in document: PDFDocument?, page: PDFPage?) -> String {
        guard let document, let page, document.pageCount > 0 else { return "" }
        let index = document.index(for: page)
        guard (0..<document.pageCount).contains(index) else { return "" }
        return "\(index + 1) / \(document.pageCount)"
    }

    static func index(_ input: String, count: Int) -> Int? {
        guard let n = Int(input.trimmingCharacters(in: .whitespacesAndNewlines)),
              n > 0, n <= count else { return nil }
        return n - 1
    }
}

final class PagePreviewCell: NSTableCellView {
    private var base: NSImage?

    func configure(_ page: PDFPage, layer: StrokeStore.Layer) {
        base = page.thumbnail(of: NSSize(width: 232, height: 232), for: .cropBox)
        refresh(page, layer: layer)
    }

    func refresh(_ page: PDFPage, layer: StrokeStore.Layer) {
        guard let base else { return }
        imageView?.image = Self.composite(base, page: page, layer: layer)
    }

    static func composite(_ base: NSImage, page: PDFPage, layer: StrokeStore.Layer) -> NSImage {
        guard !layer.ink.isEmpty || !layer.notes.isEmpty || !layer.pictures.isEmpty else { return base }
        let transform = page.transform(for: .cropBox)
        let box = page.bounds(for: .cropBox).applying(transform)
        guard box.width > 0, box.height > 0,
              let pixels = base.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: pixels.width, height: pixels.height,
                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return base }
        let rect = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        ctx.draw(pixels, in: rect)
        ctx.scaleBy(x: rect.width / box.width, y: rect.height / box.height)
        ctx.translateBy(x: -box.minX, y: -box.minY)
        ctx.concatenate(transform)
        layer.drawAnnotations(in: ctx)
        guard let image = ctx.makeImage() else { return base }
        return NSImage(cgImage: image, size: base.size)
    }
}

final class PageTable: NSTableView {
    weak var sidebar: PageSidebar?
    var anchor: Int?
    var contextRow = -1
    private var origin: CGPoint?
    private var collapse: Int?

    override func mouseDragged(with event: NSEvent) {
        guard let origin, let sidebar, !selectedRowIndexes.isEmpty else { return }
        let pt = convert(event.locationInWindow, from: nil)
        guard hypot(pt.x-origin.x, pt.y-origin.y) > 4 else { return }
        self.origin = nil
        collapse = nil
        let data = NSPasteboardItem()
        data.setString("pages", forType: PageSidebar.pageType)
        let item = NSDraggingItem(pasteboardWriter: data)
        let rowIndex = row(at: origin)
        guard rowIndex >= 0 else { return }
        let rect = rect(ofRow: rowIndex)
        guard let rep = bitmapImageRepForCachingDisplay(in: rect) else { return }
        cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        item.setDraggingFrame(rect, contents: image)
        sidebar.moving = selectedRowIndexes
        beginDraggingSession(with: [item], event: event, source: sidebar)
    }

    override func mouseUp(with event: NSEvent) {
        origin = nil
        if let i = collapse {
            selectRowIndexes([i], byExtendingSelection: false)
            anchor = i
            sidebar?.go(i)
            window?.makeFirstResponder(self)
        }
        collapse = nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let sidebar else { return }
        window?.makeFirstResponder(self)
        let i = row(at: convert(event.locationInWindow, from: nil))
        guard i >= 0 else { deselectAll(nil); anchor = nil; return }
        origin = convert(event.locationInWindow, from: nil)
        collapse = nil
        let flags = event.modifierFlags
        if flags.intersection([.shift,.command]).isEmpty && isRowSelected(i) && selectedRowIndexes.count > 1 {
            collapse = i
            return
        }
        if flags.contains(.shift), let start = anchor, start < numberOfRows {
            selectRowIndexes(IndexSet(integersIn: min(start,i)...max(start,i)), byExtendingSelection: flags.contains(.command))
        } else if flags.contains(.command) && isRowSelected(i) {
            deselectRow(i)
            anchor = i
        } else {
            selectRowIndexes([i], byExtendingSelection: flags.contains(.command))
            anchor = i
        }
        if isRowSelected(i) { sidebar.go(i) }
        window?.makeFirstResponder(self)
    }

    override func keyDown(with event: NSEvent) {
        guard window?.firstResponder === self else { return }
        switch event.keyCode {
        case 51,117:
            if !event.isARepeat { sidebar?.deletePages(nil) }
        case 53: deselectAll(nil); anchor = nil
        default:
            super.keyDown(with: event)
            if selectedRowIndexes.count == 1 { anchor = selectedRow; sidebar?.go(selectedRow) }
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let i = row(at: convert(event.locationInWindow, from: nil))
        guard i >= 0, let sidebar else { return nil }
        window?.makeFirstResponder(self)
        contextRow = i
        if !isRowSelected(i) { selectRowIndexes([i], byExtendingSelection: false); anchor = i }
        let result = NSMenu()
        for (title, action) in sidebar.actions {
            result.addItem(withTitle: title, action: action, keyEquivalent: "").target = sidebar
        }
        return result
    }
}

final class PageSidebar: NSView, NSTableViewDataSource, NSTableViewDelegate, NSDraggingSource {
    static let pageType = NSPasteboard.PasteboardType("io.github.AmberY1618.Chalk.pages")
    var moving = IndexSet()
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }
    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard (0...count).contains(row) else { return [] }
        tableView.setDropRow(row, dropOperation: .above)
        if info.draggingSource as? PageSidebar === self {
            return PageOrder.moving(moving, before: row, count: count) == nil ? [] : .move
        }
        return ImageDrop.accepts(info.draggingPasteboard) ? .copy : []
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        if info.draggingSource as? PageSidebar === self {
            guard let order = PageOrder.moving(moving, before: row, count: count) else { return false }
            let selected = IndexSet(order.indices.filter { moving.contains(order[$0]) })
            owner?.reorder(order, selecting: selected)
            return true
        }
        guard let owner, let doc = owner.pdfView.document else { return false }
        let generation = owner.store.generation
        return ImageDrop.receive(info.draggingPasteboard) { [weak owner] images in
            guard let owner, owner.pdfView.document === doc, owner.store.generation == generation else { return false }
            return owner.insertImages(images, at: row)
        }
    }
    weak var owner: MainWindowController?
    let table = PageTable()
    let footer = NSButton(title: "", target: nil, action: nil)
    private var dirty = IndexSet()
    private var timer: Timer?

    func markChanged(_ index: Int) {
        guard index >= 0 else { return }
        dirty.insert(index)
        if timer == nil { scheduleRefresh() }
        else { timer?.fireDate = Date(timeIntervalSinceNow: 0.35) }
    }

    private func scheduleRefresh() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            self?.refreshVisible()
        }
    }

    private func refreshVisible() {
        timer = nil
        guard let owner, let doc = owner.pdfView.document else { dirty = []; return }
        if owner.canvas?.isDrawing == true { scheduleRefresh(); return }
        let pending = dirty
        dirty = []
        let visible = table.rows(in: table.visibleRect)
        guard visible.length > 0 else { return }
        for i in visible.location..<NSMaxRange(visible) where pending.contains(i) && i < doc.pageCount {
            guard let cell = table.view(atColumn: 0, row: i, makeIfNecessary: false) as? PagePreviewCell,
                  let page = doc.page(at: i) else { continue }
            cell.refresh(page, layer: owner.store.layer(i))
        }
    }
    var actions: [(String,Selector)] {
        [(L("insertBlank"), #selector(insertPage(_:))),
         (L("duplicate"), #selector(duplicate(_:))),
         (L("exportSelected"), #selector(exportPages(_:))),
         (L("deleteSelected"), #selector(deletePages(_:)))]
    }
    var selected: IndexSet { table.selectedRowIndexes }
    var count: Int { owner?.pdfView.document?.pageCount ?? 0 }

    override func layout() {
        super.layout()
        guard bounds.width >= 100 else { return }
        let height = bounds.width.rounded() - 2
        guard table.rowHeight != height else { return }
        // Keep the same part of the top row visible while the divider moves.
        let clip = table.enclosingScrollView?.contentView
        let top = table.visibleRect.minY / (table.rowHeight + table.intercellSpacing.height)
        table.rowHeight = height
        if let clip {
            var rect = clip.bounds
            rect.origin.y = top * (height + table.intercellSpacing.height)
            clip.scroll(to: clip.constrainBoundsRect(rect).origin)
        }
        updateCount()
    }

    func setup(_ controller: MainWindowController) {
        owner = controller
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        table.headerView = nil
        table.style = .plain
        table.autoresizingMask = [.width]
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.rowHeight = 148
        table.intercellSpacing = .zero
        table.backgroundColor = .underPageBackgroundColor
        table.selectionHighlightStyle = .regular
        let column = NSTableColumn(identifier: .init("page"))
        column.width = 140
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.draggingDestinationFeedbackStyle = .regular
        table.registerForDraggedTypes([Self.pageType] + ImageDrop.types)
        table.sidebar = self
        table.delegate = self
        table.dataSource = self
        scroll.documentView = table
        footer.target = controller
        footer.action = #selector(MainWindowController.jumpToPage(_:))
        footer.isBordered = false
        footer.toolTip = L("jumpPrompt") + " (⌘J)"
        footer.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        footer.alignment = .center
        for v in [scroll,footer] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),scroll.bottomAnchor.constraint(equalTo: footer.topAnchor),
            footer.leadingAnchor.constraint(equalTo: leadingAnchor),footer.trailingAnchor.constraint(equalTo: trailingAnchor),
            footer.heightAnchor.constraint(equalToConstant: 32),footer.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(followPage),
            name: .PDFViewPageChanged, object: controller.pdfView)
    }

    private weak var observedClip: NSClipView?

    @objc private func didScroll() {
        guard let owner else { return }
        let view = owner.pdfView
        let position = PageNavigation.position(in: view.document, page: PageNavigation.readingPage(in: view))
        if position != owner.window?.subtitle { followPage() }
    }

    @objc func followPage() {
        // The page being read can change while the user keeps a thumbnail selection.
        updateCount()
        guard let view = owner?.pdfView, let doc = view.document, let page = PageNavigation.readingPage(in: view),
              window?.firstResponder !== table, selected.count <= 1, table.numberOfRows == doc.pageCount else { return }
        let i = doc.index(for: page)
        if i < doc.pageCount && !selected.contains(i) { highlight([i]) }
    }

    func highlight(_ indexes: IndexSet) {
        table.selectRowIndexes(indexes, byExtendingSelection: false)
        table.anchor = indexes.first
        if let first = indexes.first { table.scrollRowToVisible(first) }
        updateCount()
    }
    func reload(_ indexes: IndexSet) {
        timer?.invalidate()
        timer = nil
        dirty = []
        let clip = owner?.pdfView.documentView?.enclosingScrollView?.contentView
        if observedClip !== clip {
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSView.boundsDidChangeNotification, object: observedClip)
            observedClip = clip
            if let clip {
                clip.postsBoundsChangedNotifications = true
                center.addObserver(self, selector: #selector(didScroll), name: NSView.boundsDidChangeNotification, object: clip)
            }
        }
        table.reloadData()
        highlight(indexes)
    }
    func go(_ i: Int) {
        guard let view = owner?.pdfView, let page = view.document?.page(at: i) else { return }
        owner?.canvas?.finishText()
        owner?.canvas?.resetPageState()
        view.go(to: page)
        updateCount()
    }
    func numberOfRows(in tableView: NSTableView) -> Int { count }
    func tableViewSelectionDidChange(_ notification: Notification) { updateCount() }
    func updateCount() {
        guard let owner else { return }
        let view = owner.pdfView
        let position = PageNavigation.position(in: view.document, page: PageNavigation.readingPage(in: view))
        owner.window?.subtitle = position
        footer.isEnabled = !position.isEmpty
        let selectionCount = selected.count
        let title = selectionCount > 1 ? position + "  ·  ✓ \(selectionCount)" : position
        let width = (title as NSString).size(withAttributes: [.font: footer.font ?? NSFont.systemFont(ofSize: 13)]).width
        footer.title = position.isEmpty || width > bounds.width - 10 ? position : title
        let summary = position + " · " + L("count", count, selectionCount)
        footer.setAccessibilityLabel(summary)
        footer.toolTip = summary + " · " + L("jumpPrompt") + " (⌘J)"
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard let owner, let page = owner.pdfView.document?.page(at: row) else { return nil }
        let id = NSUserInterfaceItemIdentifier("preview")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? PagePreviewCell ?? PagePreviewCell()
        if cell.identifier == nil {
            cell.identifier = id
            let preview = NSImageView(), label = NSTextField(labelWithString: "")
            preview.imageScaling = .scaleProportionallyUpOrDown
            label.alignment = .center
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            for v in [preview,label] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
            cell.imageView = preview
            cell.textField = label
            NSLayoutConstraint.activate([
                preview.topAnchor.constraint(equalTo: cell.topAnchor,constant: 6),
                preview.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                preview.widthAnchor.constraint(equalTo: preview.heightAnchor),
                preview.heightAnchor.constraint(equalTo: cell.heightAnchor, constant: -32),
                label.centerXAnchor.constraint(equalTo: cell.centerXAnchor),label.bottomAnchor.constraint(equalTo: cell.bottomAnchor,constant: -4)
            ])
        }
        cell.configure(page, layer: owner.store.layer(row))
        cell.textField?.stringValue = "\(row+1)"
        return cell
    }

    @objc func exportPages(_ sender: Any?) { owner?.presentExport(selectedOnly: true) }
    @objc func insertPage(_ sender: Any?) { owner?.insertBlank(after: table.contextRow) }
    @objc func duplicate(_ sender: Any?) { owner?.duplicatePage(table.contextRow) }
    @objc func deletePages(_ sender: Any?) { owner?.deletePages(selected) }
}
