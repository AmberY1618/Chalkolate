import AppKit
import PDFKit
import PDFInkCore

enum PageExport {
    static func range(_ first: String, _ last: String, count: Int) -> IndexSet? {
        guard let x = Int(first), let y = Int(last), x > 0, x <= y, y <= count else { return nil }
        return IndexSet(integersIn: (x-1)..<y)
    }

    static func write(_ source: PDFDocument, store: StrokeStore, pages: IndexSet,
                      teacher: Bool, to url: URL, protecting original: URL) throws {
        guard let end = pages.last, end < source.pageCount,
              !PDFOutput.sameFile(url, original) else { throw PDFOutput.Failure.invalid }
        let all = pages.count == source.pageCount
        let doc = all ? source : PDFDocument()
        let layers = all ? store : StrokeStore()
        if !all {
            for (dest, index) in pages.enumerated() {
                guard let data = source.page(at: index)?.dataRepresentation,
                      let page = PDFDocument(data: data)?.page(at: 0) else { throw PDFOutput.Failure.invalid }
                doc.insert(page, at: dest)
                layers.setLayer(store.layer(index).indexed(dest), at: dest)
            }
        }
        if teacher {
            try PDFOutput.saveTeacher(doc, store: layers, to: url, protecting: original)
        } else {
            try FlattenedExporter.export(document: doc, store: layers, to: url)
        }
    }
}

final class ExportOptions: NSObject, NSTextFieldDelegate, NSOpenSavePanelDelegate {
    let format = NSPopUpButton(), scope = NSPopUpButton()
    let first = NSTextField(string: "1"), last = NSTextField()
    let count: Int, current: Int, selected: IndexSet
    weak var panel: NSSavePanel?
    var pages: IndexSet? {
        switch scope.indexOfSelectedItem {
        case 0: return IndexSet(integersIn: 0..<count)
        case 1: return [current]
        case 2: return PageExport.range(first.stringValue, last.stringValue, count: count)
        default: return selected.isEmpty ? nil : selected
        }
    }

    init(_ panel: NSSavePanel, count: Int, current: Int, selected: IndexSet, selectedOnly: Bool) {
        self.panel = panel
        self.count = count
        self.current = current
        self.selected = selected
        super.init()
        format.addItems(withTitles: [L("studentFormat"), L("teacherFormat")])
        scope.addItems(withTitles: [L("allPages", count), L("currentPage", current+1), L("range"), L("selectedPages", selected.count)])
        scope.autoenablesItems = false
        scope.item(at: 3)?.isEnabled = !selected.isEmpty
        scope.selectItem(at: selectedOnly && !selected.isEmpty ? 3 : 0)
        scope.target = self
        scope.action = #selector(refresh)
        last.stringValue = String(count)
        for field in [first,last] {
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        let row = NSStackView(views: [scope, first, NSTextField(labelWithString: L("to")), last])
        let stack = NSStackView(views: [format,row])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 8,left: 10,bottom: 8,right: 10)
        stack.frame.size = stack.fittingSize
        panel.accessoryView = stack
        panel.delegate = self
        refresh()
    }

    func panel(_ sender: Any, validate url: URL) throws {
        guard pages != nil else {
            throw NSError(domain: "Chalk", code: 1, userInfo: [NSLocalizedDescriptionKey: L("invalidRange")])
        }
    }

    func controlTextDidChange(_ obj: Notification) { refresh() }
    @objc func refresh() {
        first.isEnabled = scope.indexOfSelectedItem == 2
        last.isEnabled = first.isEnabled
        panel?.message = pages == nil ? L("rangeHint", count) : L("exportCopy")
    }
}
