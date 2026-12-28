import AppKit

struct Release: Decodable {
    let tag_name: String
    let body: String?
    let draft: Bool
    let prerelease: Bool

    static func version(_ tag: String) -> [Int]? {
        let parts = (tag.hasPrefix("v") ? String(tag.dropFirst()) : tag)
            .split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }) else { return nil }
        let numbers = parts.compactMap { Int($0) }
        return numbers.count == 3 ? numbers : nil
    }

    static func newest(_ data: Data, after installed: String) throws -> Release? {
        guard let current = version(installed) else { throw URLError(.cannotParseResponse) }
        let releases = try JSONDecoder().decode([Release].self, from: data)
        var best = current
        var result: Release?
        for release in releases where !release.draft && !release.prerelease {
            guard let number = version(release.tag_name), best.lexicographicallyPrecedes(number) else { continue }
            best = number
            result = release
        }
        return result
    }
}

final class Updates: NSObject {
    static let interval: TimeInterval = 86400
    static func due(now: Date, last: Date?) -> Bool {
        guard let last else { return true }
        return last > now || now.timeIntervalSince(last) >= interval
    }

    private let prefs = UserDefaults.standard
    private let disabled = "Chalkolate.noAutoCheck"
    private let last = "Chalkolate.lastCheck"
    private let skip = "Chalkolate.skipTag"
    private var timer: Timer?
    private var busy = false
    private var interactive = false
    private var pending: Release?
    private var checkItem: NSMenuItem!
    private var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }

    func install(in menu: NSMenu) {
        checkItem = menu.addItem(withTitle: L("checkUpdates"), action: #selector(checkNow), keyEquivalent: "")
        checkItem.target = self
        let toggle = menu.addItem(withTitle: L("autoUpdates"), action: #selector(toggleAuto(_:)), keyEquivalent: "")
        toggle.target = self
        toggle.state = prefs.bool(forKey: disabled) ? .off : .on
        schedule()
    }

    @objc private func toggleAuto(_ item: NSMenuItem) {
        let off = item.state == .on
        prefs.set(off, forKey: disabled)
        item.state = off ? .off : .on
        schedule()
    }

    private func schedule() {
        timer?.invalidate()
        guard !prefs.bool(forKey: disabled) else { return }
        let now = Date()
        let date = prefs.object(forKey: last) as? Date
        let delay = Self.due(now: now, last: date) ? 15 : max(15, Self.interval + (date?.timeIntervalSince(now) ?? 0))
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.fetch(manual: false)
        }
    }

    @objc private func checkNow() {
        if let pending { show(pending); return }
        fetch(manual: true)
    }

    private func fetch(manual: Bool) {
        if manual { interactive = true }
        guard !busy else { return }
        busy = true
        prefs.set(Date(), forKey: last)
        schedule()
        let url = URL(string: "https://api.github.com/repos/AmberY1618/Chalkolate/releases?per_page=50")!
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue("Chalkolate", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        let installed = current
        session.dataTask(with: request) { [weak self] data, response, error in
            let result = Result<Release?,Error> {
                guard error == nil, let data, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw URLError(.badServerResponse)
                }
                return try Release.newest(data, after: installed)
            }
            DispatchQueue.main.async { self?.finish(result) }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    private func finish(_ result: Result<Release?,Error>) {
        busy = false
        let manual = interactive
        interactive = false
        switch result {
        case .failure:
            if manual { notify(L("updateFailed")) }
        case .success(let release):
            pending = nil
            checkItem.title = L("checkUpdates")
            guard let release else {
                if manual { notify(L("upToDate", current)) }
                return
            }
            if !manual && (prefs.bool(forKey: disabled) || prefs.string(forKey: skip) == release.tag_name) { return }
            pending = release
            checkItem.title = L("updateFound", release.tag_name)
            if manual { show(release) }
        }
    }

    private func notify(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
    }

    private func show(_ release: Release) {
        let alert = NSAlert()
        alert.messageText = L("updateFound", release.tag_name)
        alert.informativeText = L("installed",current) + "\n\n" + String((release.body ?? "").prefix(900))
        alert.addButton(withTitle: L("releasePage"))
        alert.addButton(withTitle: L("later")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: L("skipVersion"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            NSWorkspace.shared.open(URL(string: "https://github.com/AmberY1618/Chalkolate/releases/tag/" + release.tag_name)!)
        case .alertThirdButtonReturn:
            prefs.set(release.tag_name, forKey: skip)
            pending = nil
            checkItem.title = L("checkUpdates")
        default: break
        }
    }
}
