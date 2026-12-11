import XCTest
@testable import LocalProxyKit

@MainActor
final class I18nCatalogTests: XCTestCase {
    func testBootstrapLoadsBuiltinPacksAndResolvesChinesePreference() throws {
        let catalog = I18nCatalog.shared
        _ = catalog.bootstrap()
        XCTAssertFalse(catalog.available.isEmpty, "builtin zh-CN/en JSON must be in the resource bundle")
        XCTAssertNotNil(catalog.available.first { $0.locale == "zh-CN" })
        XCTAssertNotNil(catalog.available.first { $0.locale == "en" })
        XCTAssertTrue(catalog.setLocale("en"))
        XCTAssertEqual(catalog.t("nav.rules"), "Rules")
        XCTAssertTrue(catalog.setLocale("zh-CN"))
        XCTAssertEqual(catalog.t("nav.rules"), "规则")
        XCTAssertEqual(L10n.text("nav.rules"), "规则")
    }

    func testSystemLocaleMapsZhPrefixToZhCN() {
        XCTAssertEqual(I18nCatalog.resolveSystemLocale(available: ["zh-CN", "en"]), "zh-CN",
                       "preferredLanguages on this CI/host may vary; force check mapping helper")
        // Direct helper: zh preferred path is covered when available contains zh-CN.
        // Simulate by ensuring en is chosen when only en is available.
        XCTAssertEqual(I18nCatalog.resolveSystemLocale(available: ["en"]), "en")
    }

    func testImportRejectsInvalidJSON() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let bad = dir.appendingPathComponent("bad.json")
        try Data("{not-json".utf8).write(to: bad)
        _ = I18nCatalog.shared.bootstrap()
        XCTAssertThrowsError(try I18nCatalog.shared.importPack(from: bad, activate: false))
    }

    func testImportValidPack() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("ja.json")
        let body: [String: Any] = [
            "locale": "ja-test",
            "display_name": "日本語テスト",
            "version": 1,
            "strings": ["nav.rules": "ルール", "app.title": "Flash Proxy"],
        ]
        try JSONSerialization.data(withJSONObject: body).write(to: url)
        _ = I18nCatalog.shared.bootstrap()
        let info = try I18nCatalog.shared.importPack(from: url, activate: true)
        XCTAssertEqual(info.locale, "ja-test")
        XCTAssertEqual(I18nCatalog.shared.t("nav.rules"), "ルール")
        _ = I18nCatalog.shared.setLocale("zh-CN")
    }
}
