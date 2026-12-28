import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {

    private let updates = Updates()
    var mainWindowController: MainWindowController?
    private var pendingURL: URL?
    var demoDirector: DemoDirector?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenuBar()

        let controller = MainWindowController()
        mainWindowController = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)

        // Support `Chalk file.pdf` from the command line (dev convenience).
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let pendingURL { controller.openPDF(at: pendingURL) }
        else if let path = args.first, path.lowercased().hasSuffix(".pdf") {
            controller.openPDF(at: URL(fileURLWithPath: path))
        } else if !CommandLine.arguments.contains(where: { $0.hasPrefix("--") }) {
            DispatchQueue.main.async { [weak controller] in controller?.offerLastDraft() }
        }

        // Dev/testing hook: synthesizes strokes and writes snapshot sequence.
        if let flagIndex = CommandLine.arguments.firstIndex(of: "--draw-test"),
           CommandLine.arguments.count > flagIndex + 1 {
            DevHarness.run(controller: controller, prefix: CommandLine.arguments[flagIndex + 1])
        }

        // Dev/testing hook: simulated tablet events (subtype/pressure/tilt).
        if let flagIndex = CommandLine.arguments.firstIndex(of: "--pressure-test"),
           CommandLine.arguments.count > flagIndex + 1 {
            DevHarness.runPressureTest(controller: controller, prefix: CommandLine.arguments[flagIndex + 1])
        }

        // Dev/testing hook: draw, save in place, export flattened.
        if let flagIndex = CommandLine.arguments.firstIndex(of: "--persist-test"),
           CommandLine.arguments.count > flagIndex + 1 {
            DevHarness.runPersistTest(controller: controller, prefix: CommandLine.arguments[flagIndex + 1])
        }

        // Dev/testing hook: draw, then quit without saving (draft autosave).
        if CommandLine.arguments.contains("--draft-test") {
            DevHarness.runDraftTest(controller: controller)
        }

        // Demo recorder: `Chalk demo.pdf --demo out.mp4` writes a product
        // demo video (H.264) composed entirely in-app.
        if let flagIndex = CommandLine.arguments.firstIndex(of: "--demo"),
           CommandLine.arguments.count > flagIndex + 1 {
            let director = DemoDirector(controller: controller,
                                        outURL: URL(fileURLWithPath: CommandLine.arguments[flagIndex + 1]))
            demoDirector = director
            director.start()
        }

        // Dev/testing hook: whiteboard create + add page + save.
        if let flagIndex = CommandLine.arguments.firstIndex(of: "--whiteboard-test"),
           CommandLine.arguments.count > flagIndex + 1 {
            DevHarness.runWhiteboardTest(controller: controller, prefix: CommandLine.arguments[flagIndex + 1])
        }

        // Dev/testing hook: `Chalk file.pdf --snapshot out.png` renders the
        // window into a PNG (no screen-recording permission needed) and quits.
        if let flagIndex = CommandLine.arguments.firstIndex(of: "--snapshot"),
           CommandLine.arguments.count > flagIndex + 1 {
            let outPath = CommandLine.arguments[flagIndex + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak controller] in
                controller?.logPageGeometry()
                controller?.writeWindowSnapshot(to: URL(fileURLWithPath: outPath))
                NSApp.terminate(nil)
            }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if demoDirector == nil, mainWindowController?.persistDraftIfNeeded() == false { return .terminateCancel }
        return .terminateNow
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    // Finder / Dock / `open -a Chalk file.pdf`
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if let controller = mainWindowController { controller.openPDF(at: url) }
        else { pendingURL = url }
    }

    // MARK: - Menu bar

    @objc private func changeLanguage(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        Localization.choose(code)
        for item in sender.menu?.items ?? [] where item.representedObject is String {
            item.state = item === sender ? .on : .off
        }
    }

    private func buildMenuBar() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: L("about"),
                        action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
                        keyEquivalent: "")
        appMenu.addItem(.separator())
        updates.install(in: appMenu)
        appMenu.addItem(.separator())
        let languageMenu = NSMenu(title: L("language"))
        appMenu.addItem(withTitle: languageMenu.title, action: nil, keyEquivalent: "").submenu = languageMenu
        for (code, name) in [("", L("system"))] + Localization.languages {
            let item = languageMenu.addItem(withTitle: name, action: #selector(changeLanguage(_:)), keyEquivalent: "")
            item.representedObject = code
            item.target = self
            item.state = code == Localization.preference() ? .on : .off
        }
        languageMenu.addItem(.separator())
        languageMenu.addItem(withTitle: L("restart"), action: nil, keyEquivalent: "").isEnabled = false
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: L("quit"),
                        action: #selector(NSApplication.terminate(_:)),
                        keyEquivalent: "q")

        // File menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: L("file"))
        fileMenuItem.submenu = fileMenu

        let newWhiteboardItem = NSMenuItem(title: L("newBoard"), action: nil, keyEquivalent: "")
        let newWhiteboardMenu = NSMenu(title: L("newBoard"))
        newWhiteboardMenu.addItem(withTitle: L("blank"),
                                  action: #selector(MainWindowController.newBlankWhiteboardAction(_:)),
                                  keyEquivalent: "n")
        newWhiteboardMenu.addItem(withTitle: L("grid"),
                                  action: #selector(MainWindowController.newGridWhiteboardAction(_:)),
                                  keyEquivalent: "")
        newWhiteboardMenu.addItem(withTitle: L("lined"),
                                  action: #selector(MainWindowController.newLinedWhiteboardAction(_:)),
                                  keyEquivalent: "")
        newWhiteboardItem.submenu = newWhiteboardMenu
        fileMenu.addItem(newWhiteboardItem)

        let addPageItem = fileMenu.addItem(withTitle: L("insert"),
                                           action: #selector(MainWindowController.addPageAction(_:)),
                                           keyEquivalent: "n")
        addPageItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: L("open"), action: #selector(MainWindowController.openDocumentAction(_:)), keyEquivalent: "o")
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: L("save"), action: #selector(MainWindowController.saveDocumentAction(_:)), keyEquivalent: "s")
        let teacher = fileMenu.addItem(withTitle: L("teacherAs"),
                                       action: #selector(MainWindowController.saveTeacherAsAction(_:)), keyEquivalent: "s")
        teacher.keyEquivalentModifierMask = [.command, .shift]
        let exportItem = fileMenu.addItem(withTitle: L("export"),
                                          action: #selector(MainWindowController.exportFlattenedAction(_:)),
                                          keyEquivalent: "e")
        exportItem.keyEquivalentModifierMask = [.command, .shift]
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: L("close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        // Edit menu (undo/redo route through the responder chain)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L("edit"))
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: L("undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: L("redo"), action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]

        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("selectAll"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: L("clear"), action: nil, keyEquivalent: "").submenu = MainWindowController.clearMenu()

        // View menu
        let viewMenuItem = NSMenuItem()
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: L("view"))
        viewMenuItem.submenu = viewMenu
        viewMenu.addItem(withTitle: L("jump"), action: #selector(MainWindowController.jumpToPage(_:)), keyEquivalent: "j")
        viewMenu.addItem(withTitle: L("zoomIn"), action: #selector(MainWindowController.zoomInAction(_:)), keyEquivalent: "+")
        viewMenu.addItem(withTitle: L("zoomOut"), action: #selector(MainWindowController.zoomOutAction(_:)), keyEquivalent: "-")
        viewMenu.addItem(withTitle: L("actual"), action: #selector(MainWindowController.actualSizeAction(_:)), keyEquivalent: "0")

        // Tools menu
        let toolsMenuItem = NSMenuItem()
        mainMenu.addItem(toolsMenuItem)
        let toolsMenu = NSMenu(title: L("tools"))
        toolsMenuItem.submenu = toolsMenu
        toolsMenu.addItem(withTitle: L("pen"), action: #selector(MainWindowController.selectPenAction(_:)), keyEquivalent: "1")
        toolsMenu.addItem(withTitle: L("marker"), action: #selector(MainWindowController.selectHighlighterAction(_:)), keyEquivalent: "2")
        toolsMenu.addItem(withTitle: L("shapes"), action: #selector(MainWindowController.selectShapeAction(_:)), keyEquivalent: "7")
        toolsMenu.addItem(withTitle: L("eraser"), action: #selector(MainWindowController.selectEraserAction(_:)), keyEquivalent: "3")
        toolsMenu.addItem(withTitle: L("text"), action: #selector(MainWindowController.selectTextAction(_:)), keyEquivalent: "4")

        toolsMenu.addItem(withTitle: L("hand"), action: #selector(MainWindowController.selectHandAction(_:)), keyEquivalent: "5")
        toolsMenu.addItem(withTitle: L("select"), action: #selector(MainWindowController.selectElementsAction(_:)), keyEquivalent: "6")
        toolsMenu.addItem(withTitle: L("crop"), action: #selector(MainWindowController.cropImage(_:)), keyEquivalent: "k")
        NSApp.mainMenu = mainMenu
    }
}
