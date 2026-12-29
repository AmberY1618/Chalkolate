import AppKit
import PDFKit
import PDFInkCore
import UniformTypeIdentifiers

final class MainWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation, NSToolbarDelegate {

    let pdfView = PDFView()
    let thumbnailView = PageSidebar()
    private let dropContainer = DropContainerView()
    private let placeholderLabel = NSTextField(labelWithString: L("drop"))

    let store = StrokeStore()
    let toolState = ToolState(defaults: .standard)
    private(set) var canvas: DrawingCanvasView?
    private lazy var autosave = AutosaveManager(store: store)
    /// Store generation at the last successful explicit save.
    private var savedGeneration: UInt64? = 0
    private var originalURL: URL?

    private var keyMonitor: Any?
    private var shapeMenu: NSPopUpButton?
    private var contextButton: NSButton?
    private var sizeMenu: NSPopUpButton?
    private var toolSegment: NSSegmentedControl?
    private var widthSegment: NSSegmentedControl?
    private var colorPopUp: NSPopUpButton?

    private(set) var fileURL: URL?
    /// Template used when this document was created as a whiteboard; Add Page
    /// appends a matching page (blank for opened PDFs).
    private(set) var whiteboardTemplate: WhiteboardTemplate?

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 800),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false)
        window.title = "Chalkolate"
        window.center()
        window.setFrameAutosaveName("ChalkMainWindow")
        super.init(window: window)
        window.delegate = self
        setUpContentView()
        setUpToolbar()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let window = self.window, event.window === window,
                  self.pdfView.document != nil, self.canvas?.session.editor == nil,
                  !(window.firstResponder is NSTextView),
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty
            else { return event }
            if window.firstResponder === self.thumbnailView.table,
               ["v","s","t","p","h","g","e"].contains(event.charactersIgnoringModifiers?.lowercased() ?? "") {
                window.makeFirstResponder(self.canvas)
            }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "v": self.toolState.tool = .hand
            case "s": self.toolState.tool = .select
            case "t": self.toolState.tool = .text
            case "p": self.toolState.tool = .pen
            case "g": self.toolState.tool = .shape
            case "h": self.toolState.tool = .highlighter
            case "e": self.toolState.tool = .eraser
            default: return event
            }
            return nil
        }

        autosave.isDrawing = { [weak self] in self?.canvas?.isDrawing == true }
        autosave.onFailure = { [weak self] error in
            self?.presentError(message: L("autosaveError"), info: error.localizedDescription)
        }
        store.onChange = { [weak self] pageIndex in
            guard let self else { return }
            self.canvas?.storeDidChange(pageIndex: pageIndex)
            self.thumbnailView.markChanged(pageIndex)
            self.window?.isDocumentEdited = true
        }
        toolState.onChange = { [weak self] in
            self?.canvas?.toolStateDidChange()
            self?.syncToolbarSelection()
        }
    }

    deinit { if let keyMonitor { NSEvent.removeMonitor(keyMonitor) } }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // MARK: - Layout

    private func setUpContentView() {
        guard let contentView = window?.contentView else { return }

        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.autoScales = true
        pdfView.displaysPageBreaks = true
        pdfView.backgroundColor = .windowBackgroundColor

        thumbnailView.setup(self)

        let splitView = NSSplitView(frame: contentView.bounds)
        splitView.isVertical = true
        splitView.dividerStyle = .thin
        thumbnailView.translatesAutoresizingMaskIntoConstraints = false
        pdfView.translatesAutoresizingMaskIntoConstraints = false
        thumbnailView.frame.size.width = 150
        pdfView.frame.size.width = max(320, splitView.bounds.width - 150 - splitView.dividerThickness)
        splitView.addArrangedSubview(thumbnailView)
        splitView.addArrangedSubview(pdfView)
        NSLayoutConstraint.activate([
            thumbnailView.widthAnchor.constraint(greaterThanOrEqualToConstant: 100),
            thumbnailView.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
            pdfView.widthAnchor.constraint(greaterThanOrEqualToConstant: 320)
        ])
        splitView.autosaveName = "ChalkolatePageSplit"
        // Prefer resizing the PDF with the window, but let divider drags override that preference.
        splitView.setHoldingPriority(NSLayoutConstraint.Priority(260), forSubviewAt: 0)

        dropContainer.wantsLayer = true
        dropContainer.onPDFDropped = { [weak self] url in
            self?.openPDF(at: url)
        }
        dropContainer.translatesAutoresizingMaskIntoConstraints = false
        splitView.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
        placeholderLabel.textColor = .secondaryLabelColor
        placeholderLabel.font = .systemFont(ofSize: 16, weight: .medium)

        contentView.addSubview(dropContainer)
        dropContainer.addSubview(splitView)
        dropContainer.addSubview(placeholderLabel)

        // Drawing overlay sits on top of the PDFView, same frame, and maps all
        // input through PDFView's page geometry.
        let canvasView = DrawingCanvasView(pdfView: pdfView, store: store, toolState: toolState)
        canvasView.onPDFDropped = dropContainer.onPDFDropped
        pdfView.addSubview(canvasView)
        dropContainer.allowsImage = { [weak self] _ in self?.pdfView.document == nil }
        dropContainer.onImagesDropped = { [weak self] images, _ in self?.insertImages(images, at: 0) ?? false }
        canvasView.allowsImage = { [weak canvasView] point in canvasView?.page(at: point) != nil }
        canvasView.onImagesDropped = { [weak canvasView] images, point in
            guard let canvasView, !canvasView.isDrawing, images.count == 1,
                  let (page,i) = canvasView.page(at: point),
                  let item = ImageDrop.item(images[0], page: i, box: page.bounds(for: .cropBox),
                                            center: canvasView.viewToPage(point, page: page)) else { NSSound.beep(); return false }
            canvasView.insertImage(item, at: i)
            return true
        }
        canvas = canvasView
        canvasView.onSelectionChange = { [weak self] in self?.syncToolbarSelection() }

        NSLayoutConstraint.activate([
            dropContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            dropContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            dropContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            dropContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            splitView.topAnchor.constraint(equalTo: dropContainer.topAnchor),
            splitView.bottomAnchor.constraint(equalTo: dropContainer.bottomAnchor),
            splitView.leadingAnchor.constraint(equalTo: dropContainer.leadingAnchor),
            splitView.trailingAnchor.constraint(equalTo: dropContainer.trailingAnchor),
            placeholderLabel.centerXAnchor.constraint(equalTo: dropContainer.centerXAnchor),
            placeholderLabel.centerYAnchor.constraint(equalTo: dropContainer.centerYAnchor),
        ])
    }

    // MARK: - Toolbar

    enum ToolbarID {
        static let shapes = NSToolbarItem.Identifier("chalk.shapes")
        static let context = NSToolbarItem.Identifier("chalk.context")
        static let clear = NSToolbarItem.Identifier("chalk.clear")
        static let tools = NSToolbarItem.Identifier("chalk.tools")
        static let color = NSToolbarItem.Identifier("chalk.color")
        static let size = NSToolbarItem.Identifier("chalk.size")
        static let width = NSToolbarItem.Identifier("chalk.width")
    }

    private func setUpToolbar() {
        let toolbar = NSToolbar(identifier: "ChalkToolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window?.toolbarStyle = .expanded
        window?.toolbar = toolbar
        syncToolbarSelection()
    }

    fileprivate func makeToolsItem() -> NSToolbarItem {
        let segment = NSSegmentedControl()
        segment.segmentCount = Self.tools.count
        segment.trackingMode = .selectOne
        segment.target = self
        segment.action = #selector(toolSegmentChanged(_:))
        let symbols = ["hand.raised","cursorarrow.rays","pencil","highlighter","square.on.circle","eraser"]
        let tips = [L("hand") + " V", L("select") + " S", L("pen") + " P", L("marker") + " H",
                    L("shapes") + " G", L("eraser") + " E", L("text") + " T"]
        for (i,tool) in Self.tools.enumerated() {
            segment.setToolTip(tips[i], forSegment: i)
            if tool == .text {
                // The system formatting symbol can render its own localized word.
                let label = L("text")
                segment.setLabel(label, forSegment: i)
                let font = segment.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
                let width = (label as NSString).size(withAttributes: [.font: font]).width
                segment.setWidth(max(44, ceil(width) + 18), forSegment: i)
            } else {
                let icon = NSImage(systemSymbolName: symbols[i], accessibilityDescription: tips[i])
                segment.setImage(icon, forSegment: i)
                segment.setWidth(36, forSegment: i)
            }
        }
        segment.sizeToFit()
        segment.selectedSegment = Self.tools.firstIndex(of: toolState.tool) ?? 2
        toolSegment = segment
        let item = NSToolbarItem(itemIdentifier: ToolbarID.tools)
        item.label = L("tools")
        item.view = segment
        return item
    }

    fileprivate func makeColorItem() -> NSToolbarItem {
        let popUp = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 60, height: 24), pullsDown: false)
        popUp.imagePosition = .imageOnly
        popUp.setAccessibilityLabel(L("color"))
        popUp.widthAnchor.constraint(equalToConstant: 54).isActive = true
        for (index, preset) in ToolState.presetColors.enumerated() {
            let menuItem = NSMenuItem(title: preset.name, action: nil, keyEquivalent: "")
            menuItem.image = Self.swatchImage(for: preset.color)
            menuItem.tag = index
            popUp.menu?.addItem(menuItem)
        }
        popUp.menu?.addItem(.separator())
        let custom = NSMenuItem(title: L("custom"), action: nil, keyEquivalent: "")
        custom.tag = -1
        popUp.menu?.addItem(custom)
        popUp.target = self
        popUp.action = #selector(colorChanged(_:))
        colorPopUp = popUp
        let item = NSToolbarItem(itemIdentifier: ToolbarID.color)
        item.label = L("color")
        item.view = popUp
        return item
    }

    fileprivate func makeSizeItem() -> NSToolbarItem {
        let menu = NSPopUpButton(frame: .zero, pullsDown: false)
        for size in [9, 10, 12, 14, 16, 18, 20, 24, 28, 32, 36, 48, 60, 72] {
            menu.addItem(withTitle: "\(size) pt")
            menu.lastItem?.tag = size
        }
        menu.selectItem(withTag: Int(toolState.fontSize))
        menu.target = self
        menu.action = #selector(sizeChanged(_:))
        menu.sizeToFit()
        sizeMenu = menu
        let item = NSToolbarItem(itemIdentifier: ToolbarID.size)
        item.label = L("fontSize")
        item.view = menu
        return item
    }

    @objc private func sizeChanged(_ sender: NSPopUpButton) {
        toolState.fontSize = CGFloat(sender.selectedTag())
    }

    fileprivate func makeWidthItem() -> NSToolbarItem {
        let segment = NSSegmentedControl(
            images: ToolState.widthPresets.map { preset in
                let icon = NSImage(size: NSSize(width: 22, height: 14), flipped: false) { rect in
                    let path = NSBezierPath()
                    path.move(to: CGPoint(x: 3, y: rect.midY))
                    path.line(to: CGPoint(x: rect.width-3, y: rect.midY))
                    path.lineWidth = preset.width
                    path.lineCapStyle = .round
                    NSColor.black.setStroke()
                    path.stroke()
                    return true
                }
                icon.isTemplate = true
                icon.accessibilityDescription = preset.name
                return icon
            },
            trackingMode: .selectOne,
            target: self,
            action: #selector(widthChanged(_:)))
        for (index, preset) in ToolState.widthPresets.enumerated() {
            segment.setWidth(32, forSegment: index)
            segment.setToolTip(preset.name, forSegment: index)
        }
        segment.sizeToFit()
        segment.setAccessibilityLabel(L("width"))
        widthSegment = segment
        let item = NSToolbarItem(itemIdentifier: ToolbarID.width)
        item.label = L("width")
        item.visibilityPriority = .high
        item.view = segment
        return item
    }

    private static func swatchImage(for color: StrokeColor) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            NSColor(calibratedRed: color.red, green: color.green, blue: color.blue, alpha: 1).setFill()
            path.fill()
            NSColor.gray.setStroke()
            path.stroke()
            return true
        }
    }

    private static let tools: [Tool] = [.hand,.select,.pen,.highlighter,.shape,.eraser,.text]

    private func syncToolbarSelection() {
        toolSegment?.selectedSegment = Self.tools.firstIndex(of: toolState.tool) ?? -1
        updateToolbarItems()
        syncContext()
        let chosen = canvas?.selectedShape
        let geometry = toolState.tool == .shape || chosen != nil
        let kind = chosen?.shape ?? toolState.kind
        let dash = chosen?.dashed ?? toolState.dashed
        if let i = ShapeKind.allCases.firstIndex(of: kind) {
            shapeMenu?.selectItem(withTag: 2*i + (dash ? 1 : 0))
        }
        let width = chosen?.baseWidth ?? (geometry ? toolState.shapeWidth : toolState.baseWidth)
        widthSegment?.selectedSegment = ToolState.widthPresets.firstIndex { $0.width == width } ?? -1
        sizeMenu?.selectItem(withTag: Int(toolState.fontSize))
        let color = chosen?.color ?? toolState.color
        let preset = ToolState.presetColors.firstIndex { $0.color == color }
        colorPopUp?.lastItem?.image = preset == nil ? Self.swatchImage(for: color) : nil
        colorPopUp?.selectItem(withTag: preset ?? -1)
        colorPopUp?.toolTip = colorPopUp?.selectedItem?.title
    }

    @objc private func toolSegmentChanged(_ sender: NSSegmentedControl) {
        let tools = Self.tools
        guard (0..<tools.count).contains(sender.selectedSegment) else { return }
        toolState.tool = tools[sender.selectedSegment]
        if window?.firstResponder === thumbnailView.table { window?.makeFirstResponder(canvas) }
    }

    @objc private func colorChanged(_ sender: NSPopUpButton) {
        guard let selected = sender.selectedItem else { return }
        if selected.tag == -1 {
            let panel = NSColorPanel.shared
            panel.setTarget(self)
            panel.setAction(#selector(customColorPicked(_:)))
            panel.orderFront(nil)
        } else if (0..<ToolState.presetColors.count).contains(selected.tag) {
            let value = ToolState.presetColors[selected.tag].color
            if canvas?.selectedShape != nil { canvas?.modifyShape { $0.color = value } }
            else { toolState.color = value }
        }
    }

    @objc private func customColorPicked(_ sender: NSColorPanel) {
        if canvas?.selectedShape != nil, let rgb = sender.color.usingColorSpace(.deviceRGB) {
            canvas?.modifyShape { $0.color = StrokeColor(red:rgb.redComponent,green:rgb.greenComponent,blue:rgb.blueComponent) }
        } else { toolState.setColor(from: sender.color) }
    }

    @objc private func widthChanged(_ sender: NSSegmentedControl) {
        guard (0..<ToolState.widthPresets.count).contains(sender.selectedSegment) else { return }
        let width = ToolState.widthPresets[sender.selectedSegment].width
        if canvas?.selectedShape != nil { canvas?.modifyShape { $0.baseWidth = width } }
        else if toolState.tool == .shape { toolState.shapeWidth = width }
        else { toolState.baseWidth = width }
    }

    @objc private func shapeChanged(_ sender: NSPopUpButton) {
        let tag = sender.selectedTag()
        guard (0..<(2*ShapeKind.allCases.count)).contains(tag) else { return }
        let kind = ShapeKind.allCases[tag/2]
        let dash = tag % 2 == 1
        if let stroke = canvas?.selectedShape {
            if kind.box, let a = stroke.samples.first?.point, let b = stroke.samples.last?.point,
               abs(a.x-b.x) < 0.5 || abs(a.y-b.y) < 0.5 {
                NSSound.beep()
                syncToolbarSelection()
                return
            }
            canvas?.modifyShape { $0.shape = kind; $0.dashed = dash }
        } else {
            toolState.kind = kind
            toolState.dashed = dash
        }
        window?.makeFirstResponder(canvas)
    }

    // MARK: - Document handling

    private enum DraftChoice { case restore, original, cancel }

    private func askAboutDraft(_ url: URL, available: Bool) -> DraftChoice {
        let alert = NSAlert()
        alert.messageText = available ? L("restoreQuestion", url.lastPathComponent) : L("restoreUnavailable", url.lastPathComponent)
        alert.informativeText = available
            ? L("draftInfo")
            : L("draftConflict")
        if available { alert.addButton(withTitle: L("restore")) }
        alert.addButton(withTitle: L("original"))
        alert.addButton(withTitle: L("cancel")).keyEquivalent = "\u{1b}"
        let result = alert.runModal()
        if available && result == .alertFirstButtonReturn { return .restore }
        if result == (available ? .alertSecondButtonReturn : .alertFirstButtonReturn) { return .original }
        return .cancel
    }

    func offerLastDraft() {
        guard fileURL == nil, let url = AutosaveManager.lastUnsavedPDF,
              (try? autosave.hasDraft(for: url)) == true else { return }
        openPDF(at: url)
    }

    func openPDF(at url: URL) {
        let url = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0 else {
            presentError(message: L("openError"), info: url.path)
            return
        }
        guard persistDraftIfNeeded() else { return }
        var draft: AutosaveManager.Draft?
        var skipped = false
        do {
            if try autosave.hasDraft(for: url) {
                let candidate = try? autosave.load(url)
                switch askAboutDraft(url, available: candidate != nil) {
                case .restore: draft = candidate
                case .original: skipped = true
                case .cancel: return
                }
            }
            for name in draft?.appended ?? [] {
                guard let page = WhiteboardTemplate(rawValue: name)?.makePage() else {
                    throw PDFOutput.Failure.invalid
                }
                document.insert(page, at: document.pageCount)
            }
            for edit in draft?.edits ?? [] { try edit.apply(to: document) }
            try autosave.begin(documentURL: url, appended: draft?.appended ?? [], edits: draft?.edits ?? [], keepingDraft: skipped)
            if skipped { AutosaveManager.forgetLaunchHint(for: url) }
        } catch {
            presentError(message: L("recoverError"), info: error.localizedDescription)
            return
        }
        originalURL = url
        fileURL = url
        whiteboardTemplate = nil
        canvas?.resetPageState()
        store.removeAll()
        window?.undoManager?.removeAllActions()
        let embedded = AnnotationSerializer.extract(from: document, removing: true)
        let recovered = draft?.store ?? embedded
        for stroke in recovered.allStrokes { store.add(stroke) }
        for image in recovered.imagesByPage.values.joined() { store.setImage(image, id: image.id, page: image.pageIndex) }
        for item in recovered.textsByPage.values.joined() where !item.text.isEmpty {
            store.setText(item, id: item.id, page: item.pageIndex)
        }
        autosave.markLoaded()

        pdfView.document = document
        thumbnailView.reload([0])
        pdfView.layoutDocumentView()
        if let firstPage = document.page(at: 0) {
            let top = CGPoint(x: 0, y: firstPage.bounds(for: pdfView.displayBox).maxY)
            pdfView.go(to: PDFDestination(page: firstPage, at: top))
        }
        thumbnailView.updateCount()
        dropContainer.showsPlaceholder = false
        placeholderLabel.isHidden = true
        savedGeneration = draft == nil ? store.generation : nil
        window?.isDocumentEdited = draft != nil
        window?.title = "Chalkolate — \(url.lastPathComponent)" + (draft == nil ? "" : L("restored"))
        window?.representedURL = url
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        NSLog("Chalk: opened \(url.lastPathComponent) with \(document.pageCount) pages")
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        persistDraftIfNeeded()
    }

    // MARK: - Whiteboards (notebook-style)

    static func whiteboardsDirectory() throws -> URL {
        let docs = try FileManager.default.url(for: .documentDirectory,
                                               in: .userDomainMask,
                                               appropriateFor: nil, create: true)
        let dir = docs.appendingPathComponent("Chalkolate Whiteboards", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Creates a new whiteboard as a real PDF file (so save/autosave work
    /// immediately, notebook-style) and opens it.
    func newWhiteboard(template: WhiteboardTemplate) {
        do {
            let dir = try Self.whiteboardsDirectory()
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd HH.mm"
            let stamp = formatter.string(from: Date())
            var url = dir.appendingPathComponent("Whiteboard \(stamp).pdf")
            var counter = 2
            while FileManager.default.fileExists(atPath: url.path) {
                url = dir.appendingPathComponent("Whiteboard \(stamp) (\(counter)).pdf")
                counter += 1
            }
            try template.pdfData(pageCount: 1).write(to: url)
            openPDF(at: url) // clears whiteboardTemplate, so set it after
            if fileURL == url { whiteboardTemplate = template }
            NSLog("Chalk: created %@ whiteboard at %@", template.rawValue, url.path)
        } catch {
            presentError(message: L("boardError"), info: error.localizedDescription)
        }
    }

    @objc func addPageAction(_ sender: Any?) {
        guard let doc = pdfView.document, let page = pdfView.currentPage else { return }
        insertBlank(after: doc.index(for: page))
    }

    typealias PageEdit = AutosaveManager.PageEdit
    struct PageChange {
        let edit: PageEdit
        let layer: StrokeStore.Layer
        var inverse: PageChange { PageChange(edit: edit.inverse, layer: layer) }
    }

    func insertBlank(after index: Int) {
        guard let page = pdfView.document?.page(at: index) else { return }
        let size = page.bounds(for: .cropBox).applying(page.transform(for: .cropBox)).size
        let edit = PageEdit(index: index + 1, size: size, template: (whiteboardTemplate ?? .blank).rawValue, inserting: true)
        applyPages([PageChange(edit: edit, layer: .init())], selecting: [index+1])
    }

    func insertImages(_ images: [NSImage], at gap: Int) -> Bool {
        let doc = pdfView.document
        guard !images.isEmpty, (0...(doc?.pageCount ?? 0)).contains(gap), canvas?.isDrawing != true else { return false }
        let ref = doc?.page(at: max(0,gap-1))
        let size = ref.map { $0.bounds(for: .cropBox).applying($0.transform(for: .cropBox)).size } ?? WhiteboardTemplate.pageSize
        var changes = [PageChange]()
        for (k,image) in images.enumerated() {
            let i = gap+k
            guard let item = ImageDrop.item(image, page: i, box: CGRect(origin: .zero,size: size),
                                            center: CGPoint(x: size.width/2,y: size.height/2)) else { return false }
            var layer = StrokeStore.Layer()
            layer.pictures = [item]
            changes.append(PageChange(edit: PageEdit(index: i,size: size,template: "blank",inserting: true),layer: layer))
        }
        if doc != nil {
            applyPages(changes, selecting: IndexSet(integersIn: gap..<(gap+images.count)))
            return true
        }
        do {
            let newDoc = PDFDocument()
            let newStore = StrokeStore()
            for change in changes {
                try change.edit.apply(to: newDoc)
                newStore.setLayer(change.layer, at: change.edit.index)
            }
            let dir = try Self.whiteboardsDirectory()
            let url = dir.appendingPathComponent("Images - " + UUID().uuidString + ".pdf")
            let data = try PDFOutput.teacherData(newDoc, store: newStore)
            try data.write(to: url, options: .withoutOverwriting)
            openPDF(at: url)
            return fileURL == url
        } catch { presentError(message: L("imageError"), info: error.localizedDescription); return false }
    }

    func reorder(_ order: [Int], selecting indexes: IndexSet) {
        guard let doc = pdfView.document, canvas?.isDrawing != true else { return }
        let previous = thumbnailView.selected
        canvas?.finishText()
        canvas?.resetPageState()
        do { try PageOrder.apply(order, to: doc, store: store) }
        catch { presentError(message: L("moveError"), info: error.localizedDescription); return }
        autosave.record(PageEdit(index: 0, size: .zero, template: "blank", inserting: false, order: order))
        window?.undoManager?.registerUndo(withTarget: self) {
            $0.reorder(PageOrder.inverse(order), selecting: previous)
        }
        window?.undoManager?.setActionName(L("movePages"))
        pdfView.layoutDocumentView()
        thumbnailView.reload(indexes)
        if let first = indexes.first { thumbnailView.go(first) }
        _ = persistDraftIfNeeded()
    }

    func duplicatePage(_ index: Int) {
        canvas?.finishText()
        guard let page = pdfView.document?.page(at: index), let data = page.dataRepresentation else {
            NSSound.beep(); return
        }
        let edit = PageEdit(index: index+1, size: page.bounds(for: .cropBox).size,
                            template: "blank", inserting: true, content: data)
        let layer = store.layer(index).indexed(index+1, freshIDs: true)
        applyPages([PageChange(edit: edit, layer: layer)], selecting: [index+1])
    }

    func deletePages(_ indexes: IndexSet) {
        guard let doc = pdfView.document, let first = indexes.first, indexes.count < doc.pageCount,
              let last = indexes.last, last < doc.pageCount else { NSSound.beep(); return }
        canvas?.finishText()
        var changes = [PageChange]()
        for i in indexes.reversed() {
            guard let page = doc.page(at: i), let data = page.dataRepresentation,
                  PDFDocument(data: data)?.pageCount == 1 else {
                presentError(message: L("notDeleted"), info: L("undoError", i+1))
                return
            }
            let edit = PageEdit(index: i, size: page.bounds(for: .cropBox).size,
                                template: "blank", inserting: false, content: data)
            changes.append(PageChange(edit: edit, layer: store.layer(i)))
        }
        applyPages(changes, selecting: [min(first,doc.pageCount-indexes.count-1)])
    }

    // Keep the old layers in the undo operation only. Drafts need page bytes
    // on insertion (including undo after saving), never on deletion.
    private func applyPages(_ changes: [PageChange], selecting indexes: IndexSet) {
        guard let doc = pdfView.document, canvas?.isDrawing != true else { return }
        canvas?.finishText()
        let old = thumbnailView.selected
        do {
            var count = doc.pageCount
            let pages: [PDFPage?] = try changes.map { change in
                let edit = change.edit
                guard edit.index >= 0, edit.index <= count else { throw PDFOutput.Failure.invalid }
                if edit.inserting { count += 1; return try edit.newPage() }
                guard count > 1, edit.index < count else { throw PDFOutput.Failure.invalid }
                count -= 1
                return nil
            }
            canvas?.resetPageState()
            for (change,page) in zip(changes,pages) {
                var edit = change.edit
                if let page { doc.insert(page, at: edit.index) }
                else { doc.removePage(at: edit.index); edit.content = nil }
                store.shiftPages(at: edit.index, inserting: edit.inserting)
                if edit.inserting { store.setLayer(change.layer, at: edit.index) }
                autosave.record(edit)
            }
        } catch { presentError(message: L("editError"), info: error.localizedDescription); return }
        window?.undoManager?.registerUndo(withTarget: self) {
            $0.applyPages(changes.reversed().map { $0.inverse }, selecting: old)
        }
        window?.undoManager?.setActionName(L("editPages"))
        pdfView.layoutDocumentView()
        thumbnailView.reload(indexes)
        if let first = indexes.first { thumbnailView.go(first) }
        _ = persistDraftIfNeeded()
    }

    @objc func paste(_ sender: Any?) { canvas?.pasteImage(from: .general) }
    private var singleElement: (PageImage?, PageText?) {
        guard let canvas else { return (nil,nil) }
        if let image = canvas.selectedImage { return (image,nil) }
        guard canvas.selection.ids.count == 1, let id = canvas.selection.ids.first else { return (nil,nil) }
        let page = canvas.selection.page
        return (store.images(on: page).first { $0.id == id }, store.texts(on: page).first { $0.id == id })
    }

    private func syncContext() {
        guard let button = contextButton else { return }
        let note = singleElement.1
        button.title = note != nil ? L("editText") : (canvas?.picture.cropping == true ? L("cancelCrop") : L("crop"))
    }

    @objc private func editElement(_ sender: Any?) {
        if let note = singleElement.1 { canvas?.editSelectedNote(note) }
        else { cropImage(sender) }
    }

    @objc func cropImage(_ sender: Any?) {
        guard let image = singleElement.0, let canvas else { NSSound.beep(); return }
        if toolState.tool != .hand {
            toolState.tool = .hand
            canvas.picture = ImageSession(id: image.id, page: image.pageIndex)
        }
        window?.makeFirstResponder(canvas)
        canvas.toggleCrop()
    }
    @objc func selectShapeAction(_ sender: Any?) { toolState.tool = .shape }
    @objc func selectHandAction(_ sender: Any?) { toolState.tool = .hand }
    @objc func selectElementsAction(_ sender: Any?) { toolState.tool = .select }

    @objc func newBlankWhiteboardAction(_ sender: Any?) { newWhiteboard(template: .blank) }
    @objc func newGridWhiteboardAction(_ sender: Any?) { newWhiteboard(template: .grid) }
    @objc func newLinedWhiteboardAction(_ sender: Any?) { newWhiteboard(template: .lined) }

    /// Unsaved ink survives via the draft; explicit save clears it.
    @discardableResult
    func persistDraftIfNeeded() -> Bool {
        canvas?.finishText()
        guard fileURL != nil, store.generation != savedGeneration else { return true }
        do {
            try autosave.saveNow()
            return true
        } catch {
            presentError(message: L("draftError"), info: error.localizedDescription)
            return false
        }
    }

    /// Dev/demo: wipe in-memory ink, undo history, and any autosaved draft so
    /// a scripted run starts from a clean slate and leaves none behind.
    func discardDraftAndInk() {
        store.removeAll()
        window?.undoManager?.removeAllActions()
        try? autosave.clearDraft()
        savedGeneration = store.generation
        window?.isDocumentEdited = false
    }

    /// Dev/testing: renders the window's content view into a PNG.
    func writeWindowSnapshot(to url: URL) {
        NSLog("Chalk: snapshot state: scale=%.2f currentPage=%@ visible=%d docView=%@",
              pdfView.scaleFactor,
              pdfView.currentPage.map { String(describing: pdfView.document?.index(for: $0)) } ?? "nil",
              pdfView.visiblePages.count,
              NSStringFromRect(pdfView.documentView?.frame ?? .zero))
        guard let image = composeWindowImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        try? data.write(to: url)
        NSLog("Chalk: snapshot written to %@", url.path)
    }

    /// Composes what the user sees into a CGImage (backing-scale pixels).
    /// Used by snapshots and the demo recorder.
    func composeWindowImage() -> CGImage? {
        guard let contentView = window?.contentView else { return nil }
        // PDFView draws through Metal-backed layers that cacheDisplay can't
        // capture, so compose the snapshot manually: the view hierarchy first
        // (chrome, sidebar, drawing overlay), then the visible PDF pages drawn
        // through the same page→view transforms the app uses. Any coordinate
        // bug shows up as misregistration between pages and ink.
        let bounds = contentView.bounds
        guard let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        contentView.cacheDisplay(in: bounds, to: rep)

        let scale = CGFloat(rep.pixelsWide) / bounds.width
        guard let ctx = CGContext(data: nil, width: rep.pixelsWide, height: rep.pixelsHigh,
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)

        // Layer 1: PDF pages at their on-screen positions.
        ctx.setFillColor(CGColor(gray: 0.3, alpha: 1))
        ctx.fill(bounds)
        if pdfView.document != nil {
            for page in pdfView.visiblePages {
                let pageRectInContent = contentView.convert(
                    pdfView.convert(page.bounds(for: pdfView.displayBox), from: page), from: pdfView)
                ctx.saveGState()
                // Convert to the CG context's bottom-left origin if needed.
                let flippedY = contentView.isFlipped
                    ? bounds.height - pageRectInContent.maxY
                    : pageRectInContent.minY
                ctx.translateBy(x: pageRectInContent.minX, y: flippedY)
                ctx.scaleBy(x: pageRectInContent.width / page.bounds(for: pdfView.displayBox).width,
                            y: pageRectInContent.height / page.bounds(for: pdfView.displayBox).height)
                ctx.setFillColor(.white)
                ctx.fill(page.bounds(for: pdfView.displayBox))
                page.draw(with: pdfView.displayBox, to: ctx)
                ctx.restoreGState()
            }
        }

        // Layer 2: the captured view hierarchy (sidebar, overlay ink, chrome)
        // composited on top, letting the PDF show through where views are clear.
        if let viewImage = rep.cgImage {
            ctx.saveGState()
            ctx.scaleBy(x: 1 / scale, y: 1 / scale)
            ctx.setBlendMode(.multiply) // white view backgrounds pass the pages through
            ctx.draw(viewImage, in: CGRect(x: 0, y: 0,
                                           width: CGFloat(rep.pixelsWide), height: CGFloat(rep.pixelsHigh)))
            ctx.restoreGState()
        }

        return ctx.makeImage()
    }

    private func presentError(message: String, info: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.alertStyle = .warning
        alert.runModal()
    }

    // MARK: - Menu actions

    @objc func openDocumentAction(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = false
        panel.beginSheetModal(for: window!) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.openPDF(at: url)
        }
    }

    @objc func saveDocumentAction(_ sender: Any?) {
        guard let current = fileURL, let window, window.attachedSheet == nil else { return }
        canvas?.finishText()
        let alert = NSAlert()
        alert.messageText = L("saveQuestion", current.lastPathComponent)
        alert.informativeText = L("saveInfo") + "\n\n" + current.path
        alert.addButton(withTitle: L("saveAs"))
        alert.addButton(withTitle: L("cancel")).keyEquivalent = "\u{1b}"
        let replace = alert.addButton(withTitle: L("overwrite"))
        replace.hasDestructiveAction = true
        replace.keyEquivalent = ""
        switch alert.runModal() {
        case .alertFirstButtonReturn: chooseOutput()
        case .alertThirdButtonReturn:
            guard fileURL == current else { return }
            saveTeacher(to: current, confirmedOverwrite: true)
        default: break
        }
    }

    @objc func saveTeacherAsAction(_ sender: Any?) { chooseOutput() }
    @objc func exportFlattenedAction(_ sender: Any?) { presentExport() }

    private func chooseOutput() {
        guard let current = fileURL, let window else { return }
        canvas?.finishText()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = current.deletingLastPathComponent()
        panel.nameFieldStringValue = current.deletingPathExtension().lastPathComponent +
            " - " + L("teacherName") + ".pdf"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let target = panel.url, self.fileURL == current else { return }
            self.saveTeacher(to: target)
        }
    }

    func presentExport(selectedOnly: Bool = false) {
        guard let current = fileURL, let window, let doc = pdfView.document,
              let page = pdfView.currentPage, let original = originalURL else { return }
        canvas?.finishText()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.directoryURL = current.deletingLastPathComponent()
        panel.nameFieldStringValue = current.deletingPathExtension().lastPathComponent + " - " + L("exportName") + ".pdf"
        let options = ExportOptions(panel, count: doc.pageCount, current: doc.index(for: page),
                                    selected: thumbnailView.selected, selectedOnly: selectedOnly)
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let target = panel.url, self.fileURL == current,
                  self.pdfView.document === doc, let pages = options.pages else { return }
            do {
                guard !PDFOutput.sameFile(current, target), !PDFOutput.sameFile(original, target)
                    else { throw PDFOutput.Failure.original }
                guard try !self.autosave.hasDraft(for: target) else { throw PDFOutput.Failure.stale }
                try PageExport.write(doc, store: self.store, pages: pages,
                                     teacher: options.format.indexOfSelectedItem == 1, to: target, protecting: original)
            } catch { self.presentError(message: L("exportError"), info: error.localizedDescription) }
        }
    }

    private func saveFailed(_ error: Error) {
        let safe = persistDraftIfNeeded()
        presentError(message: safe ? L("saveFailed") : L("stayOpen"),
                     info: error.localizedDescription)
    }

    private func saveTeacher(to target: URL, confirmedOverwrite: Bool = false) {
        guard let document = pdfView.document, let original = originalURL, let current = fileURL else { return }
        canvas?.finishText()
        do {
            if confirmedOverwrite {
                guard target == current else { throw PDFOutput.Failure.original }
                try PDFOutput.overwriteConfirmed(document, store: store, current: current, expected: autosave.modified)
            } else {
                guard !PDFOutput.sameFile(target, current) else { throw PDFOutput.Failure.original }
                guard try !autosave.hasDraft(for: target) else { throw PDFOutput.Failure.stale }
                try PDFOutput.saveTeacher(document, store: store, to: target, protecting: original)
            }
        } catch {
            saveFailed(error)
            return
        }
        do {
            try autosave.clearDraft()
            try autosave.begin(documentURL: target)
            savedGeneration = store.generation
            fileURL = target
            window?.isDocumentEdited = false
            window?.representedURL = target
            window?.title = "Chalkolate — \(target.lastPathComponent)"
        } catch {
            presentError(message: L("switchError"), info: error.localizedDescription)
        }
    }

    func exportFlattened(to outURL: URL) throws {
        guard let document = pdfView.document, let original = originalURL, let current = fileURL else { return }
        canvas?.finishText()
        guard !PDFOutput.sameFile(original, outURL), !PDFOutput.sameFile(current, outURL) else {
            throw PDFOutput.Failure.original
        }
        guard try !autosave.hasDraft(for: outURL) else { throw PDFOutput.Failure.stale }
        try FlattenedExporter.export(document: document, store: store, to: outURL)
    }

    @objc func jumpToPage(_ sender: Any?) {
        guard let window, let doc = pdfView.document, let page = PageNavigation.readingPage(in: pdfView),
              canvas?.isDrawing != true else { return }
        let alert = NSAlert()
        alert.messageText = L("jumpPrompt")
        alert.informativeText = L("jumpRange", doc.pageCount)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
        field.stringValue = String(doc.index(for: page) + 1)
        alert.accessoryView = field
        alert.addButton(withTitle: L("go"))
        alert.addButton(withTitle: L("cancel")).keyEquivalent = "\u{1b}"
        alert.window.initialFirstResponder = field
        while alert.runModal() == .alertFirstButtonReturn {
            if let index = PageNavigation.index(field.stringValue, count: doc.pageCount) {
                thumbnailView.highlight([index])
                thumbnailView.go(index)
                window.makeFirstResponder(canvas)
                return
            }
            alert.messageText = L("invalidPage")
            field.selectText(nil)
        }
    }

    @objc func zoomInAction(_ sender: Any?) { pdfView.zoomIn(sender) }
    @objc func zoomOutAction(_ sender: Any?) { pdfView.zoomOut(sender) }
    @objc func actualSizeAction(_ sender: Any?) { pdfView.scaleFactor = 1.0 }

    @objc func selectTextAction(_ sender: Any?) { toolState.tool = .text }
    @objc func selectPenAction(_ sender: Any?) { toolState.tool = .pen }
    @objc func selectHighlighterAction(_ sender: Any?) { toolState.tool = .highlighter }
    @objc func selectEraserAction(_ sender: Any?) { toolState.tool = .eraser }

    static func clearMenu() -> NSMenu {
        let menu = NSMenu(title: L("clear"))
        menu.addItem(withTitle: L("clearPage"), action: #selector(clearPage(_:)), keyEquivalent: "")
        menu.addItem(withTitle: L("clearAllMenu"), action: #selector(clearDocument(_:)), keyEquivalent: "")
        return menu
    }

    @objc func clearPage(_ sender: Any?) {
        guard let doc = pdfView.document, let page = pdfView.currentPage, let canvas,
              !canvas.isDrawing else { return }
        canvas.clearAnnotations(page: doc.index(for: page))
    }

    @objc func clearDocument(_ sender: Any?) {
        guard let doc = pdfView.document, let canvas, !canvas.isDrawing else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("clearQuestion")
        alert.informativeText = L("clearInfo", doc.pageCount)
        alert.addButton(withTitle: L("cancel")).keyEquivalent = "\r"
        alert.addButton(withTitle: L("clearAll")).hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn, pdfView.document === doc else { return }
        canvas.clearAnnotations(page: nil)
    }

    @objc func undo(_ sender: Any?) { window?.undoManager?.undo() }
    @objc func redo(_ sender: Any?) { window?.undoManager?.redo() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(undo(_:)): return window?.undoManager?.canUndo ?? false
        case #selector(redo(_:)): return window?.undoManager?.canRedo ?? false
        default: return true
        }
    }

    override func responds(to aSelector: Selector!) -> Bool {
        // Disable document-dependent menu items until a PDF is open.
        let docSelectors: Set<Selector> = [
            #selector(saveTeacherAsAction(_:)), #selector(saveDocumentAction(_:)), #selector(exportFlattenedAction(_:)),
            #selector(jumpToPage(_:)), #selector(zoomInAction(_:)), #selector(zoomOutAction(_:)), #selector(actualSizeAction(_:)),
            #selector(addPageAction(_:)), #selector(clearPage(_:)), #selector(clearDocument(_:)),
        ]
        if let sel = aSelector, docSelectors.contains(sel), pdfView.document == nil {
            return false
        }
        return super.responds(to: aSelector)
    }
}

extension MainWindowController {
    /// Dev: dump page placement geometry for snapshot debugging.
    func logPageGeometry() {
        guard let contentView = window?.contentView, let doc = pdfView.document else { return }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let r = contentView.convert(pdfView.convert(page.bounds(for: pdfView.displayBox), from: page), from: pdfView)
            NSLog("Chalk: page %d rectInContent=%@", i, NSStringFromRect(r))
        }
        NSLog("Chalk: contentView bounds=%@ flipped=%d", NSStringFromRect(contentView.bounds), contentView.isFlipped ? 1 : 0)
    }
}

extension MainWindowController {
    static func settings(for tool: Tool, shape: Bool, element: Bool) -> [NSToolbarItem.Identifier] {
        if shape || tool == .shape { return [ToolbarID.shapes, ToolbarID.color, ToolbarID.width] }
        switch tool {
        case .pen, .highlighter: return [ToolbarID.color, ToolbarID.width]
        case .text: return [ToolbarID.color, ToolbarID.size]
        case .select, .hand: return element ? [ToolbarID.context] : []
        default: return []
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        let (image,note) = singleElement
        let settings = Self.settings(for: toolState.tool, shape: canvas?.selectedShape != nil,
                                     element: image != nil || note != nil)
        return [ToolbarID.tools, .flexibleSpace] + settings + [ToolbarID.clear]
    }

    // AppKit draws a background and reserves space even for hidden custom views.
    // Keep only the active controls, preserving shared items and their focus.
    private func updateToolbarItems() {
        guard let toolbar = window?.toolbar else { return }
        let wanted = toolbarDefaultItemIdentifiers(toolbar)
        for (i, item) in toolbar.items.enumerated().reversed() where !wanted.contains(item.itemIdentifier) {
            toolbar.removeItem(at: i)
        }
        for (i, id) in wanted.enumerated() where i >= toolbar.items.count || toolbar.items[i].itemIdentifier != id {
            toolbar.insertItem(withItemIdentifier: id, at: i)
        }
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [ToolbarID.tools, .flexibleSpace, ToolbarID.context, ToolbarID.shapes, ToolbarID.color,
         ToolbarID.size, ToolbarID.width, ToolbarID.clear]
    }

    func toolbar(_ toolbar: NSToolbar,
                 itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch itemIdentifier {
        case ToolbarID.shapes:
            let item = NSToolbarItem(itemIdentifier: ToolbarID.shapes)
            let menu = NSPopUpButton()
            for (i,title) in [L("line"),L("arrow"),L("doubleArrow"),L("rectangle"),L("ellipse")].enumerated() {
                for j in 0...1 {
                    menu.addItem(withTitle: title + (j == 1 ? " · " + L("dashed") : " · " + L("solid")))
                    menu.lastItem?.tag = 2*i+j
                }
                if i < 4 { menu.menu?.addItem(.separator()) }
            }
            menu.target = self
            menu.action = #selector(shapeChanged(_:))
            menu.sizeToFit()
            item.view = menu
            item.label = L("style")
            shapeMenu = menu
            return item
        case ToolbarID.context:
            let item = NSToolbarItem(itemIdentifier: ToolbarID.context)
            let button = NSButton(title: L("editText"), target: self, action: #selector(editElement(_:)))
            button.sizeToFit()
            contextButton = button
            item.view = button
            item.label = L("editElement")
            syncContext()
            return item
        case ToolbarID.clear:
            let item = NSMenuToolbarItem(itemIdentifier: ToolbarID.clear)
            item.label = L("clear")
            item.toolTip = L("clearTip")
            item.image = NSImage(systemSymbolName: "trash", accessibilityDescription: item.label)
            item.showsIndicator = true
            item.menu = Self.clearMenu()
            return item
        case ToolbarID.tools: return makeToolsItem()
        case ToolbarID.color: return makeColorItem()
        case ToolbarID.size: return makeSizeItem()
        case ToolbarID.width: return makeWidthItem()
        default: return nil
        }
    }
}
