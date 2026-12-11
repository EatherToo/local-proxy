import AppKit
import Foundation

/// Pluggable UI language packs (JSON). Decoupled from control-plane config.
public final class I18nCatalog: @unchecked Sendable {
    public static let shared = I18nCatalog()

    public struct PackInfo: Equatable, Sendable {
        public let locale: String
        public let displayName: String
        public let builtin: Bool
    }

    private let lock = NSLock()
    private var packs: [String: LanguagePack] = [:]
    private var activeLocale = "zh-CN"
    private var fallbackLocale = "en"
    private var onChangeHandlers: [UUID: () -> Void] = [:]

    public var locale: String {
        lock.lock(); defer { lock.unlock() }
        return activeLocale
    }

    public var available: [PackInfo] {
        lock.lock(); defer { lock.unlock() }
        return packs.values.sorted { $0.locale < $1.locale }.map {
            PackInfo(locale: $0.locale, displayName: $0.displayName, builtin: $0.builtin)
        }
    }

    /// Call before building any UI. Loads builtin + imported packs and resolves locale.
    @discardableResult
    public func bootstrap() -> String {
        lock.lock()
        packs = Self.loadAllPacks()
        let prefs = Self.readPrefs()
        let resolved: String
        if let saved = prefs.uiLocale, packs[saved] != nil {
            resolved = saved
        } else {
            resolved = Self.resolveSystemLocale(available: Array(packs.keys))
            var next = prefs
            next.uiLocale = resolved
            Self.writePrefs(next)
        }
        activeLocale = resolved
        fallbackLocale = packs["en"] != nil ? "en" : (packs["zh-CN"] != nil ? "zh-CN" : resolved)
        lock.unlock()
        return resolved
    }

    public func t(_ key: String) -> String {
        ensureBootstrapped()
        lock.lock()
        let primary = packs[activeLocale]?.strings[key]
        let fallback = packs[fallbackLocale]?.strings[key]
        lock.unlock()
        return primary ?? fallback ?? key
    }

    private func ensureBootstrapped() {
        lock.lock()
        let empty = packs.isEmpty
        lock.unlock()
        if empty { _ = bootstrap() }
    }

    public func format(_ key: String, _ args: CVarArg...) -> String {
        let template = t(key)
        return String(format: template, locale: Locale(identifier: locale), arguments: args)
    }

    @discardableResult
    public func setLocale(_ locale: String) -> Bool {
        lock.lock()
        guard packs[locale] != nil else { lock.unlock(); return false }
        activeLocale = locale
        lock.unlock()
        var prefs = Self.readPrefs()
        prefs.uiLocale = locale
        Self.writePrefs(prefs)
        notify()
        return true
    }

    /// Validate, copy into Application Support packs/, optionally activate.
    @discardableResult
    public func importPack(from url: URL, activate: Bool = true) throws -> PackInfo {
        let data = try Data(contentsOf: url)
        let pack = try Self.decodePack(data, builtin: false)
        let dir = Self.packsDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent("\(pack.locale).json")
        try data.write(to: dest, options: .atomic)
        lock.lock()
        packs[pack.locale] = pack
        lock.unlock()
        if activate { _ = setLocale(pack.locale) }
        else { notify() }
        return PackInfo(locale: pack.locale, displayName: pack.displayName, builtin: false)
    }

    public func observe(_ handler: @escaping () -> Void) -> UUID {
        let id = UUID()
        lock.lock()
        onChangeHandlers[id] = handler
        lock.unlock()
        return id
    }

    public func removeObserver(_ id: UUID) {
        lock.lock()
        onChangeHandlers[id] = nil
        lock.unlock()
    }

    private func notify() {
        lock.lock()
        let handlers = Array(onChangeHandlers.values)
        lock.unlock()
        DispatchQueue.main.async {
            handlers.forEach { $0() }
        }
    }

    // MARK: - Paths

    public static func supportRoot() -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent("Library/Application Support/FlashProxy", isDirectory: true)
    }

    public static func packsDirectory() -> URL {
        supportRoot().appendingPathComponent("i18n/packs", isDirectory: true)
    }

    public static func prefsURL() -> URL {
        supportRoot().appendingPathComponent("prefs.json")
    }

    // MARK: - Loading

    private struct LanguagePack {
        var locale: String
        var displayName: String
        var version: Int
        var strings: [String: String]
        var builtin: Bool
    }

    private struct PrefsFile: Codable {
        var uiLocale: String?
        enum CodingKeys: String, CodingKey { case uiLocale = "ui_locale" }
    }

    private static func loadAllPacks() -> [String: LanguagePack] {
        var map: [String: LanguagePack] = [:]
        for name in ["zh-CN", "en"] {
            if let url = builtinPackURL(name: name),
               let data = try? Data(contentsOf: url),
               let pack = try? decodePack(data, builtin: true) {
                map[pack.locale] = pack
            }
        }
        let dir = packsDirectory()
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension.lowercased() == "json" {
                if let data = try? Data(contentsOf: url), let pack = try? decodePack(data, builtin: false) {
                    map[pack.locale] = pack
                }
            }
        }
        return map
    }

    /// Resolve builtin JSON without touching `Bundle.module`.
    /// SPM's `Bundle.module` fatalErrors when its resource bundle is absent (packaged .app).
    private static func builtinPackURL(name: String) -> URL? {
        let fm = FileManager.default
        let fileName = "\(name).json"
        for root in builtinResourceRoots() {
            for rel in ["i18n/\(fileName)", fileName] {
                let url = root.appendingPathComponent(rel)
                if fm.isReadableFile(atPath: url.path) { return url }
            }
            if let bundle = Bundle(url: root), root.pathExtension == "bundle" {
                if let url = bundle.url(forResource: name, withExtension: "json", subdirectory: "i18n") { return url }
                if let url = bundle.url(forResource: name, withExtension: "json") { return url }
            }
        }
        return nil
    }

    private static func builtinResourceRoots() -> [URL] {
        let fm = FileManager.default
        let spmName = "FlashProxy_FlashProxyKit.bundle"
        var roots: [URL] = []
        var seen = Set<String>()
        func add(_ url: URL) {
            let path = url.standardizedFileURL.path
            guard !seen.contains(path), fm.fileExists(atPath: path) else { return }
            seen.insert(path)
            roots.append(url)
        }
        if let res = Bundle.main.resourceURL {
            add(res)
            add(res.appendingPathComponent("i18n"))
            add(res.appendingPathComponent(spmName))
        }
        add(Bundle.main.bundleURL.appendingPathComponent(spmName))
        // Packaged .app: Contents/Resources already covered; also app-root SPM bundle.
        let exeDir = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS")
        add(exeDir.deletingLastPathComponent().appendingPathComponent("Resources"))
        add(exeDir.deletingLastPathComponent().appendingPathComponent("Resources/\(spmName)"))
        add(Bundle.main.bundleURL.appendingPathComponent(spmName))

        // Development: walk from this source file to find package Resources / .build bundle.
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            add(dir.appendingPathComponent("Resources"))
            add(dir.appendingPathComponent("Resources/i18n"))
            for arch in ["arm64-apple-macosx", "x86_64-apple-macosx"] {
                for config in ["debug", "release"] {
                    add(dir.appendingPathComponent(".build/\(arch)/\(config)/\(spmName)"))
                }
            }
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }
        return roots
    }

    private static func decodePack(_ data: Data, builtin: Bool) throws -> LanguagePack {
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let obj,
              let locale = obj["locale"] as? String, !locale.isEmpty,
              let stringsObj = obj["strings"] as? [String: Any] else {
            throw NSError(domain: "I18nCatalog", code: 1, userInfo: [NSLocalizedDescriptionKey: "invalid pack"])
        }
        var strings: [String: String] = [:]
        for (k, v) in stringsObj {
            if let s = v as? String { strings[k] = s }
        }
        guard !strings.isEmpty else {
            throw NSError(domain: "I18nCatalog", code: 2, userInfo: [NSLocalizedDescriptionKey: "empty strings"])
        }
        let display = (obj["display_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = obj["version"] as? Int ?? 1
        return LanguagePack(
            locale: locale,
            displayName: (display?.isEmpty == false) ? display! : locale,
            version: version,
            strings: strings,
            builtin: builtin
        )
    }

    static func resolveSystemLocale(available: [String]) -> String {
        let preferred = Locale.preferredLanguages
        for raw in preferred {
            let lower = raw.lowercased()
            if lower.hasPrefix("zh"), available.contains("zh-CN") { return "zh-CN" }
            if lower.hasPrefix("en"), available.contains("en") { return "en" }
            if available.contains(raw) { return raw }
            let base = String(raw.split(separator: "-").first ?? Substring(raw))
            if let hit = available.first(where: { $0.lowercased().hasPrefix(base.lowercased()) }) {
                return hit
            }
        }
        if available.contains("en") { return "en" }
        if available.contains("zh-CN") { return "zh-CN" }
        return available.sorted().first ?? "en"
    }

    private static func readPrefs() -> PrefsFile {
        let url = prefsURL()
        guard let data = try? Data(contentsOf: url),
              let prefs = try? JSONDecoder().decode(PrefsFile.self, from: data) else {
            return PrefsFile(uiLocale: nil)
        }
        return prefs
    }

    private static func writePrefs(_ prefs: PrefsFile) {
        let root = supportRoot()
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(prefs) else { return }
        try? data.write(to: prefsURL(), options: .atomic)
    }
}
