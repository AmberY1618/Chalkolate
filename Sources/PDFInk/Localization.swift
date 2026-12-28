import Foundation

enum Localization {
    static let languages = [
        ("zh-Hans", "简体中文"), ("en", "English"), ("ja", "日本語"),
        ("ko", "한국어"), ("es", "Español"), ("fr", "Français"), ("ru", "Русский")
    ]
    private static let key = "Chalk.interfaceLanguage"

    static func preference(_ defaults: UserDefaults = .standard) -> String {
        guard let code = defaults.string(forKey: key), languages.contains(where: { $0.0 == code })
        else { return "" }
        return code
    }

    static func choose(_ code: String, defaults: UserDefaults = .standard) {
        if code.isEmpty { defaults.removeObject(forKey: key) }
        else if languages.contains(where: { $0.0 == code }) { defaults.set(code, forKey: key) }
    }

    static func resolve(_ choice: String, system: String?) -> String {
        if languages.contains(where: { $0.0 == choice }) { return choice }
        let parts = (system ?? "").lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard let prefix = parts.first else { return "en" }
        if prefix == "zh" {
            if parts.contains("hans") { return "zh-Hans" }
            return parts.contains(where: { ["hant","hk","tw","mo"].contains($0) }) ? "en" : "zh-Hans"
        }
        return languages.first(where: { $0.0 == prefix })?.0 ?? "en"
    }

    // Capture once, before AppKit builds the menus. The preference is for the next launch.
    static let current = resolve(preference(), system: Locale.preferredLanguages.first)

    static func configureAppKit() {
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleLanguages"] = [current]
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    static var root: URL {
        if Bundle.main.bundleURL.pathExtension == "app", let url = Bundle.main.resourceURL { return url }
        // Makefile command-line builds and integration tests run from the project root.
        return URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources")
    }

    static func strings(_ code: String, at root: URL = root) throws -> [String:String] {
        let data = try Data(contentsOf: root.appendingPathComponent(code + ".lproj/Localizable.strings"))
        return try PropertyListDecoder().decode([String:String].self, from: data)
    }

    static let table: [String:String] = {
        let english = (try? strings("en")) ?? [:]
        guard current != "en", let translated = try? strings(current) else { return english }
        return english.merging(translated) { _, local in local }
    }()
}

func L(_ key: String, _ values: CustomStringConvertible...) -> String {
    let text = Localization.table[key] ?? key
    guard !values.isEmpty else { return text }
    return String(format: text, arguments: values.map { $0.description })
}
