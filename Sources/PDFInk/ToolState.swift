import AppKit
import PDFInkCore

/// Current tool/color/width selection, shared by toolbar, menus, and canvas.
final class ToolState {

    static let presetColors: [(name: String, color: StrokeColor)] = [
        (L("black"), StrokeColor(red: 0.10, green: 0.10, blue: 0.10)),
        (L("blue"), StrokeColor(red: 0.00, green: 0.35, blue: 0.95)),
        (L("red"), StrokeColor(red: 0.90, green: 0.15, blue: 0.15)),
        (L("green"), StrokeColor(red: 0.05, green: 0.60, blue: 0.25)),
        (L("yellow"), StrokeColor(red: 1.00, green: 0.85, blue: 0.10)),
        (L("purple"), StrokeColor(red: 0.55, green: 0.20, blue: 0.85)),
        (L("white"), StrokeColor(red: 1, green: 1, blue: 1)),
    ]

    /// Width presets in PDF points (pen maps 0.5–4pt at baseWidth 2).
    static let widthPresets: [(name: String, width: CGFloat)] = [
        (L("thin"), 1.0), (L("medium"), 2.0), (L("thick"), 4.0),
    ]

    var kind: ShapeKind = .line {
        didSet { defaults?.set(kind.rawValue, forKey: "Chalk.shapeKind"); onChange?() }
    }
    var dashed = false { didSet { defaults?.set(dashed, forKey: "Chalk.shapeDashed"); onChange?() } }
    var shapeWidth: CGFloat = 2 { didSet { onChange?() } }

    var onChange: (() -> Void)?

    var tool: Tool = .pen {
        didSet {
            if oldValue != tool, oldValue != .eraser { lastDrawingTool = oldValue }
            onChange?()
        }
    }

    /// The drawing tool to restore when the stylus eraser end leaves proximity.
    private(set) var lastDrawingTool: Tool = .pen

    // Explicit color choices belong to the active tool. A selected note
    // may show another color without replacing the next new note's default.
    private let defaults: UserDefaults?
    private var toolColors: [Tool: StrokeColor] = [:]
    private var inspectedTextColor: StrokeColor?
    private static func colorKey(_ tool: Tool) -> String {
        "Chalk.toolColor.v1." + tool.rawValue
    }

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        dashed = defaults?.bool(forKey: "Chalk.shapeDashed") ?? false
        if let raw = defaults?.string(forKey:"Chalk.shapeKind"), let value = ShapeKind(rawValue:raw) { kind = value }
        for tool in [Tool.pen, .highlighter, .text, .shape] {
            guard let data = defaults?.data(forKey: Self.colorKey(tool)),
                  let saved = try? JSONDecoder().decode(StrokeColor.self, from: data),
                  [saved.red, saved.green, saved.blue, saved.alpha].allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 })
            else { continue }
            toolColors[tool] = saved
        }
    }

    func inspectTextColor(_ value: StrokeColor?) {
        guard inspectedTextColor != value else { return }
        inspectedTextColor = value
        onChange?()
    }

    var color: StrokeColor {
        get {
            if tool == .text, let inspectedTextColor { return inspectedTextColor }
            return toolColors[tool] ?? Self.presetColors[tool == .highlighter ? 4 : 0].color
        }
        set {
            if tool == .text && inspectedTextColor != nil { inspectedTextColor = newValue }
            toolColors[tool] = newValue
            if let defaults, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.colorKey(tool))
            }
            onChange?()
        }
    }
    var fontSize: CGFloat = 18 { didSet { onChange?() } }
    private var penWidth: CGFloat = 2
    private var markerWidth: CGFloat = 2
    var baseWidth: CGFloat {
        get { tool == .highlighter ? markerWidth : penWidth }
        set {
            if tool == .highlighter { markerWidth = newValue }
            else { penWidth = newValue }
            onChange?()
        }
    }

    /// Called from tablet proximity handling when the stylus is flipped.
    func stylusEnteredProximity(isEraserEnd: Bool) {
        if isEraserEnd {
            if tool != .eraser { lastDrawingTool = tool }
            tool = .eraser
        } else if tool == .eraser {
            tool = lastDrawingTool == .eraser ? .pen : lastDrawingTool
        }
    }

    var nsColor: NSColor {
        NSColor(calibratedRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
    }

    func setColor(from nsColor: NSColor) {
        guard let rgb = nsColor.usingColorSpace(.deviceRGB) else { return }
        color = StrokeColor(red: rgb.redComponent, green: rgb.greenComponent,
                            blue: rgb.blueComponent, alpha: 1.0)
    }
}
