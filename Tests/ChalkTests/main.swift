import AppKit
import PDFKit
import PDFInkCore

var checks = 0
func check(_ ok: Bool, _ message: String) {
    guard ok else { print("FAILED: \(message)"); exit(1) }
    checks += 1
}

let input = URL(fileURLWithPath: "Examples/demo_doc.pdf")
let original = try Data(contentsOf: input)
let document = PDFDocument(data: original)!
let second = PDFDocument(url: URL(fileURLWithPath: "Examples/last_question.pdf"))!
document.insert(second.page(at: 0)!, at: 1)
let page = document.page(at: 0)!
let view = PDFView(frame: CGRect(x: 0, y: 0, width: 900, height: 700))
view.displayMode = .singlePageContinuous
view.document = document
view.layoutDocumentView()
let store = StrokeStore()
let tools = ToolState()
let canvas = DrawingCanvasView(pdfView: view, store: store, toolState: tools)
view.addSubview(canvas)
tools.onChange = { canvas.toolStateDidChange() }
store.onChange = { canvas.storeDidChange(pageIndex: $0) }
let color = ToolState.presetColors[2].color
func mark(_ pageIndex: Int) -> Stroke {
    Stroke(tool: .pen, color: color, baseWidth: 2, pageIndex: pageIndex, samples: [
        StrokeSample(point: CGPoint(x: 115, y: pageIndex == 0 ? 155 : 500), pressure: 0.3),
        StrokeSample(point: CGPoint(x: 272, y: pageIndex == 0 ? 159 : 506), pressure: 0.9)
    ])
}
canvas.performAdd(mark(0))
tools.tool = .text
let anchor = CGPoint(x: 90, y: 200)
func point(_ pt: CGPoint) -> CGPoint { canvas.convert(view.convert(pt, from: page), from: view) }
let phrase = "速度 v = 12 m/s"
canvas.textMouseDown(point(anchor), page: page, index: 0, doubleClick: false)
let editor = canvas.session.editor!
editor.insertText(phrase, replacementRange: NSRange(location: 0, length: 0))
check(store.texts(on: 0).first?.text == phrase, "native edit snapshot")
tools.tool = .pen
check(canvas.session.editor == nil, "pen commits text")
canvas.textOverlay.needsDisplay = false
canvas.performAdd(mark(1))
check(!canvas.textOverlay.needsDisplay, "adding ink does not invalidate text")
tools.tool = .text
view.scaleFactor = 2
view.layoutDocumentView()
let start = point(anchor)
canvas.textMouseDown(start, page: page, index: 0, doubleClick: false)
canvas.dragText(to: CGPoint(x: start.x + 50, y: start.y - 10))
canvas.endTextDrag()
let moved = store.texts(on: 0)[0]
check(abs(moved.anchor.x - 115) < 0.01 && abs(moved.anchor.y - 195) < 0.01, "drag at 200%")
view.go(to: document.page(at: 1)!)
view.go(to: page)
let back = canvas.viewToPage(point(moved.anchor), page: page)
check(hypot(back.x - 115, back.y - 195) < 0.01, "page return")
tools.fontSize = 24
tools.color = color
check(store.texts(on: 0)[0].fontSize == 24 && store.texts(on: 0)[0].color == color, "style")
canvas.textMouseDown(point(moved.anchor), page: page, index: 0, doubleClick: true)
check(canvas.session.editor?.string == phrase, "double click")
canvas.finishText()
check(store.allStrokes.count == 2 && store.texts(on: 0).count == 1, "mixed pages")

let teacherURL = URL(fileURLWithPath: "build/Teacher.pdf")
let studentURL = URL(fileURLWithPath: "build/Student.pdf")
let extra = PageText(pageIndex: 1, anchor: CGPoint(x: 90, y: 285), width: 310,
                     fontSize: 19, color: color, text: "加速度 acceleration\n第二页 · Page 2")
store.setText(extra, id: extra.id, page: 1)
let other = PDFAnnotation(bounds: CGRect(x: 240, y: 350, width: 16, height: 16), forType: .text, withProperties: nil)
other.userName = "PDFInk"
other.contents = "Existing note"
page.addAnnotation(other)
try PDFOutput.saveTeacher(document, store: store, to: teacherURL, protecting: input)
let saved = PDFDocument(url: teacherURL)!
check(saved.pageCount == 2, "teacher page count")
let recovered = AnnotationSerializer.extract(from: saved)
check(recovered.texts(on: 1) == [extra], "multiline bilingual text payload")
check(saved.page(at: 1)!.annotations.contains { $0.contents == extra.text }, "native FreeText contents")
check(saved.page(at: 0)!.annotations.contains { $0.contents == other.contents }, "preserve existing note")
try PDFOutput.saveTeacher(saved, store: recovered, to: teacherURL, protecting: input)
let again = PDFDocument(url: teacherURL)!
check(again.page(at: 0)!.annotations.filter { $0.type != "Popup" }.count == 3 && again.page(at: 1)!.annotations.count == 2, "no duplicates")
try FlattenedExporter.export(document: document, store: store, to: studentURL)
let flat = PDFDocument(url: studentURL)!
check(flat.pageCount == 2 && flat.page(at: 0)!.annotations.isEmpty && flat.page(at: 1)!.annotations.isEmpty, "flatten")
check(flat.page(at: 0)!.string?.contains("速度") == true, "student Chinese")
check(flat.page(at: 1)!.string?.contains("acceleration") == true, "student English")
check(try Data(contentsOf: input) == original, "original unchanged")

// No production drafts or personal PDFs are used here.
let sandbox = URL(fileURLWithPath: "build/test-drafts", isDirectory: true)
let words = StrokeStore()
let drafts = AutosaveManager(store: words, directory: sandbox)
try drafts.begin(documentURL: input)
words.setText(extra, id: extra.id, page: extra.pageIndex)
try drafts.saveNow()
let onlyText = try drafts.load(input)
check(onlyText?.store.texts(on: 1) == [extra] && onlyText?.store.allStrokes.isEmpty == true, "text-only draft")
words.setText(nil, id: extra.id, page: extra.pageIndex)
try drafts.saveNow()
check(try drafts.load(input)?.store.isEmpty == true, "empty deletion snapshot overrides embedded annotations")
drafts.appendPage(.grid)
try drafts.saveNow()
check(try drafts.load(input)?.appended == ["grid"], "appended page survives")
try drafts.clearDraft()
check(try drafts.load(input) == nil, "draft cleared")
let legacy = StrokeStore()
let oldStroke = mark(0)
legacy.add(oldStroke)
let rawLegacy = try JSONEncoder().encode(["strokesByPage": ["0": [oldStroke]]])
check(try StrokeStore.load(from: rawLegacy).allStrokes == [oldStroke], "legacy JSON without texts")
let legacyFile = PDFDocument(data: original)!
legacyFile.page(at: 0)!.addAnnotation(AnnotationSerializer.annotation(for: oldStroke))
let reopened = PDFDocument(data: legacyFile.dataRepresentation()!)!
let oldStore = AnnotationSerializer.extract(from: reopened, removing: true)
check(oldStore.allStrokes == [oldStroke] && reopened.page(at: 0)!.annotations.isEmpty, "legacy ink editable")
let beforeDelete = AnnotationSerializer.extract(from: again, removing: true)
beforeDelete.setText(nil, id: extra.id, page: 1)
AnnotationSerializer.apply(store: beforeDelete, to: again)
let deleted = PDFDocument(data: again.dataRepresentation()!)!
check(AnnotationSerializer.extract(from: deleted).texts(on: 1).isEmpty, "deleted text stays deleted")
let alias = sandbox.appendingPathComponent("source-link.pdf")
try? FileManager.default.removeItem(at: alias)
try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: input)
check(PDFOutput.sameFile(input, alias), "symlink cannot bypass source protection")
try FileManager.default.removeItem(at: alias)
do {
    try PDFOutput.saveTeacher(document, store: store, to: input, protecting: input)
    check(false, "source was overwritten")
} catch PDFOutput.Failure.original { check(try Data(contentsOf: input) == original, "reject original destination") }
try drafts.saveNow()
do {
    try PDFOutput.saveTeacher(document, store: store, to: sandbox.appendingPathComponent("missing/foo.pdf"), protecting: input)
    check(false, "write failure not reported")
} catch { check(try drafts.load(input) != nil, "failed save leaves draft") }
try drafts.clearDraft()
check(try Data(contentsOf: input) == original, "source bytes match")
let before = store.texts(on: 0)
canvas.textMouseDown(point(moved.anchor), page: page, index: 0, doubleClick: true)
let composing = canvas.session.editor!
composing.setMarkedText("jia", selectedRange: NSRange(location: 3, length: 0),
                        replacementRange: NSRange(location: 0, length: 0))
check(composing.hasMarkedText() && canvas.session.editor === composing, "IME composition stays active")
check(store.texts(on: 0) == before, "marked text excluded from draft")
composing.insertText("加", replacementRange: composing.markedRange())
canvas.finishText()
check(store.texts(on: 0)[0].text == "加" + phrase, "IME commit")
let resized = store.texts(on: 0)[0]
let zoomed = view.convert(resized.bounds, from: page)
check(abs(zoomed.width - resized.width * 2) < 0.01, "text bounds scale with page")
let oversized = PageText(pageIndex: 0, anchor: anchor, width: 90,
                         fontSize: 48, color: color, text: String(repeating: "速度\n", count: 40))
let longStore = StrokeStore()
longStore.setText(oversized, id: oversized.id, page: 0)
do {
    try PDFOutput.validate(longStore, in: document)
    check(false, "off-page text was allowed")
} catch PDFOutput.Failure.overflow { check(true, "reject clipped output") }
// Only a disposable copy may exercise the overwrite path.
let temporary = sandbox.appendingPathComponent(UUID().uuidString, isDirectory: true)
try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temporary) }
let copyURL = temporary.appendingPathComponent("课堂测试.pdf")
try original.write(to: copyURL)
let initialDate = AutosaveManager.modification(copyURL)
let copyStore = StrokeStore()
let recovery = AutosaveManager(store: copyStore, directory: temporary)
try recovery.begin(documentURL: copyURL)
copyStore.add(mark(0))
try recovery.saveNow()
check(try Data(contentsOf: copyURL) == original && AutosaveManager.modification(copyURL) == initialDate,
      "quitting with a draft leaves PDF bytes and modification date unchanged")
check(try recovery.load(copyURL)?.store.allStrokes == copyStore.allStrokes, "restore from draft")
try recovery.begin(documentURL: copyURL, keepingDraft: true)
check(try recovery.load(copyURL) != nil, "opening the original keeps skipped draft")
copyStore.removeAll()
try recovery.saveNow()
let backups = try FileManager.default.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)
    .filter { $0.lastPathComponent.contains("previous-") }
check(backups.count == 1, "first new edit archives the skipped draft")
let archived = try JSONDecoder().decode(AutosaveManager.Draft.self, from: Data(contentsOf: backups[0]))
check(archived.store.allStrokes.count == 1, "archived draft intact")
let copyDoc = PDFDocument(url: copyURL)!
do {
    try PDFOutput.overwriteConfirmed(copyDoc, store: archived.store, current: copyURL, expected: .distantPast)
    check(false, "external changes ignored")
} catch PDFOutput.Failure.stale { check(try Data(contentsOf: copyURL) == original, "refuse stale overwrite") }
try PDFOutput.overwriteConfirmed(copyDoc, store: archived.store, current: copyURL, expected: initialDate)
let written = AnnotationSerializer.extract(from: PDFDocument(url: copyURL)!)
check(written.allStrokes == archived.store.allStrokes, "explicit overwrite persists ink in copy")
check(try Data(contentsOf: input) == original, "fixture remains unchanged")
// Shape changes use the same grip locations as the live canvas.
func grip(_ item: PageText, _ handle: TextHandle) -> CGPoint {
    let frame = canvas.convert(view.convert(item.bounds, from: page), from: view)
    let area = handle.area(in: frame.insetBy(dx: -3, dy: -3))
    return CGPoint(x: area.midX, y: area.midY)
}
canvas.textMouseDown(point(resized.anchor), page: page, index: 0, doubleClick: false)
canvas.endTextDrag()
let corner = grip(resized, .corner)
check(canvas.beginResize(at: corner), "corner handle hit")
canvas.dragText(to: CGPoint(x: corner.x + 160, y: corner.y - 100))
canvas.endTextDrag()
let adjusted = store.texts(on: 0)[0]
check(abs(adjusted.width - resized.width - 80) < 0.01, "width in PDF points at 200%")
check(abs(adjusted.height - resized.height - 50) < 0.01, "height in PDF points at 200%")
check(adjusted.anchor == resized.anchor && adjusted.text == resized.text, "resize preserves origin and text")
let widthGrip = grip(adjusted, .right)
check(canvas.beginResize(at: widthGrip), "right edge grip")
canvas.dragText(to: CGPoint(x: widthGrip.x - 400, y: widthGrip.y))
canvas.endTextDrag()
let narrow = store.texts(on: 0)[0]
check(narrow.contentHeight > adjusted.contentHeight && narrow.height >= narrow.contentHeight, "wrap without clipping")
canvas.textMouseDown(point(narrow.anchor), page: page, index: 0, doubleClick: true)
let bottom = grip(narrow, .bottom)
check(canvas.beginResize(at: bottom), "resize active editor")
canvas.dragText(to: CGPoint(x: bottom.x, y: bottom.y - 60))
canvas.endTextDrag()
check(canvas.session.editor?.string == narrow.text, "resize keeps caret session")
canvas.finishText()
let resizedURL = temporary.appendingPathComponent("resized.pdf")
try PDFOutput.saveTeacher(document, store: store, to: resizedURL, protecting: input)
let reloaded = AnnotationSerializer.extract(from: PDFDocument(url: resizedURL)!)
check(reloaded.texts(on: 0) == store.texts(on: 0), "teacher PDF preserves manual size")
let droppedPDF = temporary.appendingPathComponent("第 1 讲.PDF")
try original.write(to: droppedPDF)
check(PDFDrop.file(in: [droppedPDF]) == droppedPDF, "PDF with spaces, Chinese and uppercase extension")
check(PDFDrop.file(in: [temporary, droppedPDF]) == droppedPDF, "skip non-file drag items")
check(PDFDrop.file(in: [URL(string: "https://example.com/file.pdf")!, input.deletingLastPathComponent()]) == nil,
      "ignore nonlocal URL or directory")
check(canvas.registeredDraggedTypes.contains(.fileURL), "canvas registers as native drop destination")
let empty = DropContainerView(frame: CGRect(x: 0, y: 0, width: 500, height: 500))
let child = NSView(frame: empty.bounds)
empty.addSubview(child)
check(empty.hitTest(CGPoint(x: 80, y: 90)) === empty, "empty drop target wins over nested views")
empty.showsPlaceholder = false
check(empty.hitTest(CGPoint(x: 80, y: 90)) === child, "loaded document keeps normal hit testing")
// Test color preferences in an isolated suite, never the app's settings.
func checkIndependentToolColors() {
    let suite = "ChalkTests.ToolColors." + UUID().uuidString
    let prefs = UserDefaults(suiteName: suite)!
    defer { prefs.removePersistentDomain(forName: suite) }
    let state = ToolState(defaults: prefs)
    let black = ToolState.presetColors[0].color
    let yellow = ToolState.presetColors[4].color
    let red = ToolState.presetColors[2].color
    let blue = ToolState.presetColors[1].color
    let custom = StrokeColor(red: 0.13, green: 0.61, blue: 0.37)
    check(state.color == black, "initial pen color")
    state.color = red
    state.tool = .highlighter
    check(state.color == yellow, "highlighter starts yellow")
    state.color = yellow
    state.tool = .pen
    check(state.color == red, "yellow marker does not leak into red pen")
    state.tool = .text
    check(state.color == black, "text has its own initial color")
    state.color = blue
    state.tool = .highlighter
    state.color = custom
    state.tool = .text
    check(state.color == blue, "switching back restores text color")
    state.inspectTextColor(red)
    check(state.color == red, "toolbar reflects selected note")
    state.inspectTextColor(nil)
    check(state.color == blue, "inspecting a note does not change new text color")
    let next = ToolState(defaults: prefs)
    check(next.color == red, "saved pen preference")
    next.tool = .highlighter
    check(next.color == custom, "custom marker preference")
    next.tool = .text
    check(next.color == blue, "saved text preference")
}
checkIndependentToolColors()

func checkPageImages() throws {
    let size = CGSize(width: 820, height: 460)
    let doc = PDFDocument(data: WhiteboardTemplate.blank.pdfData(pageCount: 2, size: size))!
    let model = StrokeStore()
    model.add(mark(1))
    model.setText(extra, id: extra.id, page: 1)
    let ctx = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 50, width: 200, height: 50))
    let image = PageImage(pixels: ctx.makeImage()!, page: 1, bounds: CGRect(x: 100,y: 100,width: 200,height: 100))!
    let cut = image.cropped(to: CGRect(x: 100,y: 150,width: 100,height: 50))!
    check(cut.pixels?.width == 100 && cut.pixels?.height == 50, "crop excludes hidden pixels")
    check(NSBitmapImageRep(cgImage: cut.pixels!).colorAt(x: 10,y: 10)!.alphaComponent > 0.9, "crop top half")
    model.setImage(cut, id: cut.id, page: 1)
    let edit = AutosaveManager.PageEdit(index: 1, size: size, template: "blank", inserting: true)
    try edit.apply(to: doc)
    model.shiftPages(at: 1, inserting: true)
    check(doc.pageCount == 3 && doc.page(at: 1)!.bounds(for: .cropBox).size == size, "insert landscape")
    check(model.images(on: 2).first?.pageIndex == 2 && model.texts(on: 2).first?.pageIndex == 2 &&
          model.strokes(onPage: 2).first?.pageIndex == 2 && model.images(on: 1).isEmpty, "shift all annotations")
    try edit.inverse.apply(to: doc)
    model.shiftPages(at: 1, inserting: false)
    check(model.images(on: 1) == [cut] && doc.pageCount == 2, "undo insertion")
    model.removeAll()
    model.setImage(cut, id: cut.id, page: 1)
    let drafts = AutosaveManager(store: model, directory: temporary)
    try drafts.begin(documentURL: input)
    try edit.apply(to: doc)
    model.shiftPages(at: 1, inserting: true)
    drafts.record(edit)
    try drafts.saveNow()
    let saved = try drafts.load(input)!
    let replay = PDFDocument(data: WhiteboardTemplate.blank.pdfData(pageCount: 2, size: size))!
    for step in saved.edits ?? [] { try step.apply(to: replay) }
    check(replay.pageCount == 3 && saved.store.images(on: 2) == model.images(on: 2), "recover image and added page")
    let url = temporary.appendingPathComponent("images.pdf")
    try PDFOutput.saveTeacher(doc, store: model, to: url, protecting: input)
    let copy = PDFDocument(url: url)!
    check(AnnotationSerializer.extract(from: copy).images(on: 2) == model.images(on: 2), "teacher image")
    AnnotationSerializer.apply(store: model, to: copy)
    check(copy.page(at: 2)!.annotations.count == 1, "no duplicate stamps")
    let flat = temporary.appendingPathComponent("flat-images.pdf")
    try FlattenedExporter.export(document: doc, store: model, to: flat)
    let student = PDFDocument(url: flat)!
    check(student.pageCount == 3 && student.page(at: 2)!.annotations.isEmpty, "flatten image")
    // Render in a known color space without a display-dependent thumbnail/TIFF round trip.
    let render = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                           bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    student.page(at: 2)!.draw(with: .cropBox, to: render)
    let pixel = NSBitmapImageRep(cgImage: render.makeImage()!).colorAt(x: 150, y: 285)!.usingColorSpace(.sRGB)!
    check(pixel.redComponent > 0.85 && pixel.greenComponent < 0.35 && pixel.blueComponent < 0.1, "rendered crop in student PDF")
    let pdf = PDFView(frame: CGRect(x:0,y:0,width:820,height:460))
    pdf.document = doc
    pdf.layoutDocumentView()
    let state = ToolState()
    state.tool = .hand
    let layer = DrawingCanvasView(pdfView: pdf, store: model, toolState: state)
    pdf.addSubview(layer)
    let first = doc.page(at: 0)!
    func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { layer.convert(pdf.convert(CGPoint(x:x,y:y),from:first),from:pdf) }
    var item = image
    item.pageIndex = 0
    layer.changeImage(item, id: item.id, page: 0)
    layer.imageDown(point(150,150), page:first, index:0, double:false)
    layer.imageDrag(point(180,180))
    layer.imageUp()
    check(abs(layer.selectedImage!.bounds.minX-130) < 0.1, "drag image")
    layer.imageDown(point(330,230), page:first,index:0,double:false)
    layer.imageDrag(point(430,280))
    layer.imageUp()
    check(abs(layer.selectedImage!.bounds.width-300) < 0.1, "resize image")
    layer.toggleCrop()
    layer.imageDown(point(140,145),page:first,index:0,double:false)
    layer.imageDrag(point(200,190))
    layer.imageUp()
    check(abs(layer.selectedImage!.bounds.width-60) < 0.1, "crop gesture")
}
try checkPageImages()
func checkAnnotationRemoval() throws {
    let model = StrokeStore()
    let layer = DrawingCanvasView(pdfView: view, store: model, toolState: ToolState())
    model.onChange = { layer.storeDidChange(pageIndex: $0) }
    var note = PageText(pageIndex: 0, anchor: CGPoint(x: 100, y: 190), width: 240,
                        fontSize: 14, color: color, text: "速度 v")
    note.minimumHeight = 90
    let other = PageText(pageIndex: 1, anchor: CGPoint(x: 80, y: 180), width: 180,
                         fontSize: 16, color: color, text: "Page 2")
    model.setText(note, id: note.id, page: 0)
    model.setText(other, id: other.id, page: 1)
    let pixels = NSImage(contentsOfFile: "Resources/Chalkolate.png")!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
    let image = PageImage(pixels: pixels.cropping(to: CGRect(x: 200,y: 200,width: 32,height: 32))!,
                          page: 0, bounds: note.bounds)!
    model.setImage(image, id: image.id, page: 0)
    model.add(mark(0))
    var marker = mark(0)
    marker.tool = .highlighter
    model.add(marker)
    model.add(mark(1))
    func touch(_ x: CGFloat, _ y: CGFloat) { layer.erasePoint(CGPoint(x: x,y: y), page: 0,tolerance: 8) }
    touch(320,110)
    touch(145,155)
    touch(145,155)
    layer.finishErase()
    check(model.strokes(onPage: 0).isEmpty && model.texts(on: 0) == [note], "prioritize ink across a pass")
    touch(345,110)
    layer.finishErase()
    check(model.texts(on: 0) == [note], "outside frame stays safe")
    touch(320,110)
    layer.finishErase()
    check(model.texts(on: 0).isEmpty && model.images(on: 0) == [image], "empty part of frame erases only text")
    model.setText(note, id: note.id, page: 0)
    model.add(mark(0))
    let manager = UndoManager()
    manager.groupsByEvent = false
    manager.beginUndoGrouping()
    layer.clearAnnotations(page: 0, using: manager)
    manager.endUndoGrouping()
    check(model.texts(on: 0).isEmpty && model.strokes(onPage: 0).isEmpty &&
          model.texts(on: 1) == [other] && model.strokes(onPage: 1).count == 1, "clear only current page")
    manager.undo()
    check(model.texts(on: 0) == [note] && model.strokes(onPage: 0).count == 1, "undo current page clear")
    manager.beginUndoGrouping()
    layer.clearAnnotations(page: nil, using: manager)
    manager.endUndoGrouping()
    check(model.allStrokes.isEmpty && model.texts(on: 1).isEmpty && model.images(on: 0) == [image], "clear all preserves pictures")
    manager.undo()
    check(model.texts(on: 0) == [note] && model.texts(on: 1) == [other] &&
          model.allStrokes.count == 2 && model.images(on: 0) == [image], "one undo restores both pages")
    manager.redo()
    check(model.allStrokes.isEmpty && model.texts(on: 0).isEmpty && model.texts(on: 1).isEmpty &&
          model.images(on: 0) == [image], "redo clear all")
    let snapshot = try StrokeStore.load(from: model.jsonData())
    check(snapshot.images(on: 0) == [image] && snapshot.texts(on: 0).isEmpty, "clear survives draft round trip")
    let output = temporary.appendingPathComponent("cleared.pdf")
    try PDFOutput.saveTeacher(document, store: model, to: output, protecting: input)
    let reopened = AnnotationSerializer.extract(from: PDFDocument(url: output)!)
    check(reopened.allStrokes.isEmpty && reopened.textsByPage.isEmpty && reopened.images(on: 0) == [image], "cleared PDF keeps image")
    check(try Data(contentsOf: input) == original, "original unchanged after clearing")
}
try checkAnnotationRemoval()
func checkSizingAndClipboard() throws {
    var note = PageText(pageIndex: 0, anchor: CGPoint(x: 20, y: 300), width: 300, fontSize: 18, color: color, text: "F")
    let area = CGRect(x: 0,y: 0,width: 420,height: 340)
    note.automaticWidth = true
    note.fit(on: area)
    let small = note.width
    note.text = "加速度 acceleration"
    note.fit(on: area)
    check(small < 30 && note.width > small, "grow bilingual note")
    note.text = "F"
    note.fit(on: area)
    check(note.width == small, "shrink auto note")
    note.automaticWidth = false
    note.width = 180
    note.fit(on: area)
    check(note.width == 180 && reloaded.texts(on: 0).first?.automaticWidth == false, "persist manual width")
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 73, pixelsHigh: 34, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let file = temporary.appendingPathComponent("copy.jpg")
    let jpeg = rep.representation(using: .jpeg, properties: [:])!
    try jpeg.write(to: file)
    check(ClipboardImage.decode(file: file) { _ in fatalError("read Finder icon") }?.size.width == 73, "prefer actual JPEG")
    for (type, format) in [(NSPasteboard.PasteboardType.png, NSBitmapImageRep.FileType.png), (.tiff,.tiff), (.init("public.jpeg"),.jpeg)] {
        check(ClipboardImage.decode(file: nil) { $0 == type ? rep.representation(using: format,properties: [:]) : nil } != nil, "clipboard bitmap")
    }
}
try checkSizingAndClipboard()
var group = StrokeStore.Layer()
let line = mark(0)
group.ink = [line]
group.notes = [resized]
check(group.touching(CGRect(x: 180,y: 150,width: 10,height: 10)).contains(line.id), "selection crosses stroke")
check(!group.touching(CGRect(x: 182,y: 230,width: 10,height: 10)).contains(line.id), "empty region")
check(group.touching(resized.bounds.offsetBy(dx: resized.width-1,dy:0)).contains(resized.id), "partial text selection")
group.translate([line.id,resized.id],by: CGPoint(x: 5,y: 10))
check(group.ink[0].samples[0].point.x == 120 && group.notes[0].anchor.y == resized.anchor.y+10, "move group")
let clone = group.indexed(3, freshIDs: true)
check(clone.notes[0].id != resized.id && clone.ink[0].id != line.id && clone.ink[0].pageIndex == 3, "independent IDs")
func checkPageReplay() throws {
    let doc = PDFDocument(data: original)!
    let size = doc.page(at: 0)!.bounds(for: .cropBox).size
    let copied = AutosaveManager.PageEdit(index: 1, size: size, template: "blank", inserting: true, content: doc.page(at: 0)!.dataRepresentation!)
    try copied.apply(to: doc)
    check(doc.pageCount == 2 && doc.page(at: 0) !== doc.page(at: 1) && doc.page(at: 0)?.string == doc.page(at: 1)?.string, "duplicate PDF content")
    let remove = AutosaveManager.PageEdit(index: 0,size: size,template: "blank",inserting: false,content: copied.content)
    try remove.apply(to: doc)
    check(doc.pageCount == 1, "delete first page")
    do { try remove.apply(to: doc); check(false,"last page removed") } catch { check(true,"keep final page") }
    let recovered = try JSONDecoder().decode(AutosaveManager.PageEdit.self,from: JSONEncoder().encode(remove.inverse))
    try recovered.apply(to: doc)
    check(doc.pageCount == 2 && doc.page(at: 0)?.string == page.string, "undo first page via draft")
}
try checkPageReplay()
func checkExport() throws {
    check(PageExport.range("2","4",count: 4) == [1,2,3], "inclusive range")
    check(PageExport.range("0","1",count: 4) == nil && PageExport.range("3","2",count: 4) == nil &&
          PageExport.range("2","5",count: 4) == nil, "invalid ranges")
    let doc = PDFDocument(data: original)!
    for i in 1...3 { doc.insert(PDFDocument(data: original)!.page(at: 0)!, at: i) }
    let layers = StrokeStore()
    layers.setLayer(group.indexed(3),at: 3)
    let output = temporary.appendingPathComponent("selected.pdf")
    try PageExport.write(doc, store: layers, pages: [3,1], teacher: true, to: output, protecting: input)
    let result = PDFDocument(url: output)!
    let reread = AnnotationSerializer.extract(from: result)
    check(result.pageCount == 2 && reread.texts(on: 1).first?.text == resized.text && reread.allStrokes.first?.pageIndex == 1, "selected in page order")
    try PageExport.write(doc, store: layers, pages: [3], teacher: false, to: output, protecting: input)
    let flat = PDFDocument(url: output)!
    check(flat.pageCount == 1 && AnnotationSerializer.extract(from: flat).isEmpty, "flat current page")
    check(doc.pageCount == 4 && layers.texts(on: 3).count == 1 && (try? Data(contentsOf: input)) == original, "export untouched source")
}
try checkExport()
func checkPagePreview() {
    check(PageNavigation.index(" 6 ", count: 6) == 5 && PageNavigation.index("1", count: 6) == 0, "jump bounds")
    check(["0","-1","1.5","7",""].allSatisfy { PageNavigation.index($0,count: 6) == nil }, "reject invalid jump")
    let previewDoc = PDFDocument(data: original)!
    defer { withExtendedLifetime(previewDoc) {} }
    let sample = previewDoc.page(at: 0)!
    let base = sample.thumbnail(of: NSSize(width: 232,height: 232), for: .cropBox)
    func render(_ layer: StrokeStore.Layer) -> NSImage {
        PagePreviewCell.composite(base, page: sample, layer: layer)
    }
    var layer = StrokeStore.Layer()
    check(render(layer) === base, "blank preview reuses base")
    layer.ink = [mark(0)]
    let ink = render(layer)
    check(ink.tiffRepresentation != base.tiffRepresentation, "ink preview")
    layer.notes = group.notes
    let note = render(layer)
    check(note.tiffRepresentation != ink.tiffRepresentation, "text preview")
    let pixels = base.cgImage(forProposedRect: nil,context: nil,hints: nil)!
    layer.pictures = [PageImage(pixels: pixels,page: 0,bounds: CGRect(x: 50,y: 50,width: 180,height: 180))!]
    check(render(layer).tiffRepresentation != note.tiffRepresentation, "image preview")
    check(render(.init()) === base, "clear preview restores original")
}
checkPagePreview()
func checkOrderAndDrop() throws {
    let order = PageOrder.moving([0,2],before: 4,count: 4)!
    check(order == [1,3,0,2] && PageOrder.moving([1,2],before: 2,count: 4) == nil, "move nonadjacent rows and ignore no-op")
    let doc = PDFDocument()
    let layers = StrokeStore()
    for i in 0..<4 {
        doc.insert(WhiteboardTemplate.blank.makePage(size: CGSize(width: 400+i,height: 600))!,at:i)
        layers.setLayer(group.indexed(i,freshIDs:true),at:i)
    }
    let old = layers.layer(0)
    let record = AutosaveManager.PageEdit(index:0,size:.zero,template:"blank",inserting:false,order:order)
    let replay = PDFDocument(data: doc.dataRepresentation()!)!
    try JSONDecoder().decode(AutosaveManager.PageEdit.self,from: JSONEncoder().encode(record)).apply(to: replay)
    try PageOrder.apply(order,to: doc,store: layers)
    check(doc.page(at: 2)!.bounds(for:.cropBox).width == 400 && replay.page(at: 2)!.bounds(for:.cropBox).width == 400,"draft page order")
    check(layers.layer(2).notes.first?.id == old.notes.first?.id && layers.layer(2).ink.first?.pageIndex == 2,"moved layers")
    try PageOrder.apply(PageOrder.inverse(order),to: doc,store: layers)
    check(layers.layer(0).ink == old.ink && doc.page(at: 1)!.bounds(for:.cropBox).width == 401,"undo reorder")
    let files = ["10.jpg","2.jpg"].map { temporary.appendingPathComponent($0) }
    check(ImageDrop.sorted(files).first == files.last,"numeric image order")
    let image = doc.page(at:0)!.thumbnail(of: CGSize(width:400,height:600),for:.cropBox)
    let area = CGRect(x:10,y:20,width:100,height:100)
    let placed = ImageDrop.item(image,page:0,box:area,center:CGPoint(x:11,y:119))!
    check(area.contains(placed.bounds) && abs(placed.bounds.height-80) < 0.01,"drop clamped to crop")
}
try checkOrderAndDrop()
func checkShapes() throws {
    let bounds = CGRect(x:0,y:0,width:400,height:600)
    let a = CGPoint(x:100,y:100)
    let end = CGPoint(x:200,y:180)
    let snap = ShapeKind.arrow.endpoint(from:a,to:end,constrained:true,in:bounds)
    check(abs(snap.x-snap.y) < 0.01,"45 degree snap")
    let square = ShapeKind.ellipse.endpoint(from:a,to:CGPoint(x:700,y:120),constrained:true,in:bounds)
    check(square == CGPoint(x:400,y:400),"circle at page edge")
    let layerStore = StrokeStore()
    let local = ToolState()
    local.tool = .shape
    let c = DrawingCanvasView(pdfView:view,store:layerStore,toolState:local)
    for kind in ShapeKind.allCases {
        local.kind = kind
        local.dashed = kind != .rectangle
        c.beginShape(a,index:0)
        c.shapeDrag?.stroke.samples[1].point = end
        c.shapeDrag?.changed = true
        c.finishShape()
        let stroke = layerStore.allStrokes.last!
        check(stroke.shape == kind && stroke.handles.count == (kind.box ? 4 : 2),"shape handles")
        if kind == .rectangle {
            check(StrokeGeometry.stroke(stroke,contains:CGPoint(x:150,y:100),tolerance:1) &&
                  !StrokeGeometry.stroke(stroke,contains:CGPoint(x:150,y:140),tolerance:1),"hollow box")
            check(layerStore.layer(0).touching(CGRect(x:140,y:98,width:4,height:4)).contains(stroke.id),"marquee edge")
        }
    }
    local.tool = .select
    let arrow = layerStore.allStrokes[2]
    c.selection = ElementSelection(page:0,ids:[arrow.id],bounds:arrow.pageBounds)
    check(c.beginHandle(a,index:0),"grab arrow start")
    c.shapeDrag?.stroke.samples[1].point = CGPoint(x:42,y:76)
    c.shapeDrag?.changed = true
    c.finishShape()
    check(c.selectedShape?.samples[1].point == end && c.selectedShape?.samples[0].point.x == 42,"preserve arrow direction")
    c.modifyShape { $0.baseWidth = 4; $0.color = color }
    check(c.selectedShape?.baseWidth == 4 && c.selectedShape?.color == color,"restyle")
    let doc = PDFDocument(data:original)!
    let data = try PDFOutput.teacherData(doc,store:layerStore)
    let decoded = AnnotationSerializer.extract(from:PDFDocument(data:data)!)
    check(decoded.allStrokes == layerStore.allStrokes,"editable geometry teacher roundtrip")
    check(try JSONDecoder().decode(StrokeStore.self,from:layerStore.jsonData()).allStrokes == layerStore.allStrokes,"geometry draft")
    let out = temporary.appendingPathComponent("geometry.pdf")
    try FlattenedExporter.export(document:doc,store:layerStore,to:out)
    check(PDFDocument(url:out)?.pageCount == 1,"geometry flattened")
    c.erasePoint(CGPoint(x:150,y:100),page:0,tolerance:1)
    c.finishErase()
    check(!layerStore.allStrokes.contains { $0.shape == .rectangle },"erase whole rectangle")
    c.clearAnnotations(page:0)
    check(layerStore.isEmpty,"clear shapes")
}
try checkShapes()
func checkCombinedEdits() throws {
    let doc = PDFDocument(data:WhiteboardTemplate.blank.pdfData(pageCount:3))!
    let layers = StrokeStore()
    let image = doc.page(at:0)!.thumbnail(of: CGSize(width:80,height:80),for:.cropBox)
    let item = ImageDrop.item(image,page:0,box:doc.page(at:0)!.bounds(for:.cropBox),center:CGPoint(x:150,y:150))!
    layers.setImage(item,id:item.id,page:0)
    var arrow = mark(0)
    arrow.tool = .shape
    arrow.shape = .doubleArrow
    arrow.dashed = true
    layers.add(arrow)
    let note = PageText(pageIndex:0,anchor:CGPoint(x:100,y:330),width:180,fontSize:16,color:color,text:"位移 / distance")
    layers.setText(note,id:note.id,page:0)
    let order = PageOrder.moving([0],before:3,count:3)!
    try PageOrder.apply(order,to:doc,store:layers)
    let copy = PDFDocument(data:try PDFOutput.teacherData(doc,store:layers))!
    let result = AnnotationSerializer.extract(from:copy,removing:true)
    check(result.images(on:2).first?.id == item.id && result.strokes(onPage:2).first?.shape == .doubleArrow &&
          result.texts(on:2).first?.text == note.text,"reordered teacher mixed content")
    check(result.layer(0).ink.isEmpty && result.images(on:0).isEmpty && result.texts(on:0).isEmpty,"old page has no duplicates")
    try PageOrder.apply(PageOrder.inverse(order),to:copy,store:result)
    check(result.images(on:0) == [item] && result.texts(on:0) == [note] && result.strokes(onPage:0) == [arrow],"undo after roundtrip")
    let prefs = UserDefaults(suiteName: "ShapeTest." + UUID().uuidString)!
    let state = ToolState(defaults:prefs)
    state.kind = .doubleArrow
    state.dashed = true
    let reopened = ToolState(defaults:prefs)
    check(reopened.kind == .doubleArrow && reopened.dashed,"remember shape style")
    prefs.removeObject(forKey:"Chalk.shapeDashed")
    prefs.removeObject(forKey:"Chalk.shapeKind")
}
try checkCombinedEdits()
func checkToolSettings() {
    typealias ID = MainWindowController.ToolbarID
    func settings(_ tool: Tool, shape: Bool = false, element: Bool = false) -> [NSToolbarItem.Identifier] {
        MainWindowController.settings(for: tool, shape: shape, element: element)
    }
    for tool in [Tool.pen, .highlighter] {
        check(settings(tool) == [ID.color,ID.width], "ink settings without placeholders")
    }
    check(settings(.text) == [ID.color,ID.size], "text only font size")
    check(settings(.shape) == [ID.shapes,ID.color,ID.width] && settings(.select,shape:true) == settings(.shape), "geometry settings")
    check(settings(.select).isEmpty && settings(.eraser).isEmpty && settings(.hand).isEmpty, "no empty settings")
    check(settings(.hand,element:true) == [ID.context] && settings(.select,element:true) == [ID.context], "context only")
    let state = ToolState()
    state.baseWidth = 1
    state.tool = .highlighter
    for preset in ToolState.widthPresets {
        state.baseWidth = preset.width
        check(StrokeGeometry.width(forPressure:0.5,baseWidth:state.baseWidth,tool:state.tool) == 6*preset.width,"marker thickness")
    }
    state.tool = .pen
    check(state.baseWidth == 1,"preserve pen width")
    state.tool = .highlighter
    check(state.baseWidth == 4,"preserve marker width")
}
checkToolSettings()
func checkLanguages() throws {
    let reference = try Localization.strings("en")
    check(reference.count >= 130 && Localization.languages.count == 7, "complete English resources")
    let textNames = ["zh-Hans":"文字", "en":"Text", "ja":"テキスト", "ko":"텍스트",
                     "es":"Texto", "fr":"Texte", "ru":"Текст"]
    for (code, _) in Localization.languages {
        let table = try Localization.strings(code)
        check(table["text"] == textNames[code], "text tool name " + code)
        check(Set(reference.keys) == Set(table.keys), "all keys for " + code)
        check(table.allSatisfy { key, value in
            !value.isEmpty && value.components(separatedBy: "%@").count == reference[key]?.components(separatedBy: "%@").count &&
            !value.replacingOccurrences(of: "%@", with: "").contains("%")
        }, "format arguments for " + code)
        check(Localization.resolve(code,system:"de-DE") == code, "explicit language " + code)
    }
    for (system, expected) in [("zh-CN","zh-Hans"),("zh-Hans-SG","zh-Hans"),("ja-JP","ja"),("ko-KR","ko"),
                               ("es-419","es"),("fr_CA","fr"),("ru-RU","ru"),("en-AU","en"),("de-DE","en"),("zh-Hant-TW","en")] {
        check(Localization.resolve("",system:system) == expected, "locale " + system)
    }
    let suite = "ChalkLanguageTests." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    defer { prefs.removePersistentDomain(forName:suite) }
    let before = L("language")
    Localization.choose("ja", defaults:prefs)
    check(Localization.preference(prefs) == "ja" && L("language") == before, "apply after restart only")
    Localization.choose("",defaults:prefs)
    check(Localization.preference(prefs).isEmpty, "follow system")
    check(L("saveQuestion","中文 100% %@.pdf").contains("中文 100% %@.pdf"), "literal filename")
    check(L("count",257,12).contains("257") && L("count",257,12).contains("12"), "page count arguments")
}
try checkLanguages()
func checkLegacyInk() {
    let path = CGMutablePath()
    path.move(to: .zero)
    path.addLine(to: CGPoint(x: 1,y: 2))
    path.addQuadCurve(to: CGPoint(x: 4,y: 5), control: CGPoint(x: 2,y: 4))
    path.addCurve(to: CGPoint(x: 8,y: 6), control1: .zero, control2: .zero)
    path.closeSubpath()
    let result = NSBezierPath()
    AnnotationSerializer.appendLegacy(path, to: result)
    // Core Graphics may append a move after closing a subpath.
    check(result.elementCount >= 5 && result.element(at: 2) == .curveTo &&
          result.element(at: 3) == .curveTo && result.element(at: 4) == .closePath &&
          result.bounds == path.boundingBoxOfPath, "Ventura path conversion")
    let sample = PDFDocument(data: original)!
    let old = AnnotationSerializer.annotation(for: mark(0))
    old.userName = "PDFInk"
    sample.page(at:0)!.addAnnotation(old)
    check(AnnotationSerializer.extract(from:sample).allStrokes.count == 1,"legacy PDFInk import")
}
checkLegacyInk()
func checkUpdates() throws {
    let data = Data(#"[{"tag_name":"v0.8.0","draft":false,"prerelease":false},{"tag_name":"v0.10.0","draft":false,"prerelease":false},{"tag_name":"v2.0.0","draft":false,"prerelease":true},{"tag_name":"3.0.0","draft":true,"prerelease":false}]"#.utf8)
    check(try Release.newest(data,after:"0.7.0")?.tag_name == "v0.10.0","numeric release order")
    check(try Release.newest(data,after:"0.10.0") == nil,"ignore beta and drafts")
    check(Release.version("v1.2.3/../../") == nil && Release.version("1.0-beta") == nil,"invalid tags")
    let now = Date()
    check(Updates.due(now:now,last:nil) && !Updates.due(now:now,last:now.addingTimeInterval(-86399)) &&
          Updates.due(now:now,last:now.addingTimeInterval(-86400)),"daily interval")
}
try checkUpdates()
func checkPagePosition() {
    let doc = PDFDocument(data: WhiteboardTemplate.blank.pdfData(pageCount: 12))!
    let current = doc.page(at: 5)!
    check(PageNavigation.position(in: nil, page: nil).isEmpty, "empty page indicator")
    check(PageNavigation.position(in: doc, page: doc.page(at: 0)) == "1 / 12", "first page indicator")
    check(PageNavigation.position(in: doc, page: current) == "6 / 12", "current page indicator")
    check(PageNavigation.position(in: doc, page: doc.page(at: 11)) == "12 / 12", "last page indicator")
    doc.removePage(at: 0)
    check(PageNavigation.position(in: doc, page: current) == "5 / 11", "indicator after removal")
    doc.insert(WhiteboardTemplate.blank.makePage()!, at: 0)
    check(PageNavigation.position(in: doc, page: current) == "6 / 12", "indicator after insertion")
    let order = PageOrder.moving([5], before: 12, count: 12)!
    try! PageOrder.apply(order, to: doc)
    check(PageNavigation.position(in: doc, page: current) == "12 / 12", "indicator after reorder")
}
checkPagePosition()
func checkScrolledPosition() {
    let doc = PDFDocument(data: WhiteboardTemplate.blank.pdfData(pageCount: 12))!
    let pdf = PDFView(frame: CGRect(x: 0,y: 0,width: 700,height: 550))
    pdf.displayMode = .singlePageContinuous
    pdf.document = doc
    pdf.layoutDocumentView()
    pdf.go(to: doc.page(at: 0)!)
    guard let scroll = pdf.documentView?.enclosingScrollView, let content = scroll.documentView else {
        check(false, "PDF scroll view available")
        return
    }
    let clip = scroll.contentView
    clip.scroll(to: CGPoint(x: 0, y: (content.bounds.height-clip.bounds.height)*0.72))
    scroll.reflectScrolledClipView(clip)
    let position = PageNavigation.position(in: doc, page: PageNavigation.readingPage(in: pdf))
    check(!position.isEmpty && position != "1 / 12", "counter follows scroll even with a stale PDFKit current page")
}
checkScrolledPosition()

func checkSidebarResize() {
    _ = NSApplication.shared
    let controller = MainWindowController()
    let sidebar = controller.thumbnailView
    let split = sidebar.superview as! NSSplitView
    split.autosaveName = nil
    let content = controller.window!.contentView!
    let pdf = controller.pdfView
    pdf.document = PDFDocument(data: WhiteboardTemplate.blank.pdfData(pageCount: 20))
    sidebar.reload([0, 1])
    content.layoutSubtreeIfNeeded()
    check(sidebar.frame.width == 150, "sidebar starts at original width")
    let divider = split.convert(NSPoint(x: sidebar.frame.maxX + 0.5, y: 100), to: content.superview)
    check(content.hitTest(divider) === split, "empty window lets divider receive mouse events")
    func resize(_ width: CGFloat) -> CGFloat {
        split.setPosition(width, ofDividerAt: 0)
        controller.window!.layoutIfNeeded()
        content.layoutSubtreeIfNeeded()
        let cell = sidebar.table.view(atColumn: 0, row: 0, makeIfNecessary: true) as! PagePreviewCell
        cell.layoutSubtreeIfNeeded()
        check(sidebar.selected == [0, 1], "resizing keeps selected pages")
        check(controller.canvas?.frame.size == pdf.bounds.size, "canvas follows resized PDF")
        return cell.imageView!.frame.width
    }
    let narrow = resize(110)
    check(sidebar.frame.width == 110, "drag sidebar narrower")
    let wide = resize(290)
    check(sidebar.frame.width == 290 && wide > narrow, "thumbnail grows with sidebar")
    _ = resize(500)
    check(sidebar.frame.width == 360 && pdf.frame.width >= 320, "protect reading space")
    _ = resize(20)
    check(sidebar.frame.width == 100, "keep sidebar usable")
    sidebar.table.scrollRowToVisible(13)
    let first = sidebar.table.rows(in: sidebar.table.visibleRect).location
    split.setPosition(220, ofDividerAt: 0)
    content.layoutSubtreeIfNeeded()
    check(first > 0 && sidebar.table.rows(in: sidebar.table.visibleRect).location == first,
          "resizing preserves the first visible thumbnail")
}
checkSidebarResize()
print("ALL \(checks) CHALK CHECKS PASSED")
