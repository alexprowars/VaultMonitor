import XCTest
import SwiftUI
import SwiftData
@testable import VaultMonitor

@MainActor
final class LocalizationTests: XCTestCase {
    func testAutomaticLanguageAndPersistence() throws {
        let suite = "VaultMonitorLanguage-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppLanguage.saved(in: defaults), .system)
        XCTAssertEqual(AppLanguage.system.resolved(preferred: ["ru-UA", "en"]), .ru)
        XCTAssertEqual(AppLanguage.system.resolved(preferred: ["en-GB", "ru"]), .en)
        XCTAssertEqual(AppLanguage.system.resolved(preferred: ["de", "ru_RU"]), .ru)
        XCTAssertEqual(AppLanguage.system.resolved(preferred: ["fr"]), .en)
        XCTAssertEqual(AppLanguage.en.resolved(preferred: ["ru"]), .en)
        let instance = Localization(language: .system)
        for choice in [AppLanguage.ru, .en, .system] {
            instance.save(choice, in: defaults)
            XCTAssertEqual(instance.selection.language, choice)
            XCTAssertEqual(AppLanguage.saved(in: defaults), choice)
        }
        defaults.set("unsupported", forKey: AppLanguage.preferenceKey)
        XCTAssertEqual(AppLanguage.saved(in: defaults), .system)
    }

    func testBothCatalogsAndInterpolatedValues() throws {
        let ru = Localization(language: .ru)
        let en = Localization(language: .en)
        XCTAssertEqual(ru.text("Settings"), "Настройки")
        XCTAssertEqual(en.text("Settings"), "Settings")
        let name = "db-%@.local"
        XCTAssertEqual(ru.text("Delete user \(name)?"), "Удалить пользователя db-%@.local?")
        XCTAssertEqual(en.text("Delete user \(name)?"), "Delete user db-%@.local?")
        let target = "ops"
        XCTAssertEqual(ru.text("Add \(name) to group \(target)?"), "Добавить db-%@.local в группу ops?")
        XCTAssertEqual(ru.text("Up \(name)"), "В работе db-%@.local")
        let path = TestProject.root
            .appending(path: "Localizable.json")
        let catalog = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        let entries = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
        for (key, entry) in entries {
            let languages = try XCTUnwrap(entry["localizations"] as? [String: Any])
            XCTAssertEqual(Set(languages.keys), Set(["ru", "en"]), key)
            for language in ["ru", "en"] {
                let body = try XCTUnwrap(languages[language] as? [String: Any])
                if let string = body["stringUnit"] as? [String: String], let value = string["value"] {
                    XCTAssertEqual(key.components(separatedBy: "%@").count, value.components(separatedBy: "%@").count, key)
                    XCTAssertFalse(value.isEmpty, key)
                }
            }
        }
    }

    func testNavigationUnitsAndSettingsSearch() {
        let localization = Localization.shared
        let previous = localization.selection.language
        defer { localization.select(previous) }
        localization.select(.ru)
        XCTAssertEqual(Page.dashboard.title, "Обзор")
        XCTAssertEqual(DockerSection.volumes.title, "Тома")
        XCTAssertEqual(Format.cores(1), "1 ядро")
        XCTAssertEqual(Format.cores(4), "4 ядра")
        XCTAssertEqual(Format.cores(11), "11 ядер")
        XCTAssertEqual(Format.cores(21), "21 ядро")
        XCTAssertEqual(Format.uptime(90_120), "1 день, 1 час, 2 минуты")
        XCTAssertEqual(Format.rate(1536), "1,5 КБ/с")
        XCTAssertTrue(SettingsSection.general.matches("english"))
        XCTAssertTrue(SettingsSection.terminal.matches("Размер шрифта"))
        XCTAssertTrue(SettingsSection.security.matches("touch id"))
        XCTAssertFalse(SettingsSection.monitoring.matches("touch id"))
        localization.select(.en)
        XCTAssertEqual(Page.dashboard.title, "Overview")
        XCTAssertEqual(DockerSection.volumes.title, "Volumes")
        XCTAssertEqual(Format.cores(1), "1 core")
        XCTAssertEqual(Format.cores(21), "21 cores")
        XCTAssertEqual(Format.uptime(90_120), "1 day, 1 hour, 2 minutes")
        XCTAssertEqual(Format.rate(1536), "1.5 KB/s")
        XCTAssertTrue(SettingsSection.general.matches("Русский"))
        XCTAssertTrue(SettingsSection.monitoring.matches("refresh"))
        XCTAssertTrue(SettingsSection.appearance.matches("Liquid Glass"))
        XCTAssertFalse(SettingsSection.sidebar.matches("SSH Keys"))
        XCTAssertEqual(Preferences.interval(-1), 3)
        XCTAssertEqual(Preferences.fontSize(0), 13)
    }

    func testSettingsSwitchInPlace() async throws {
        let localization = Localization.shared
        let previous = localization.selection.language
        defer { localization.select(previous) }
        let workspace = Workspace()
        let settings = SettingsView(vm: workspace.settings).environment(workspace).environment(\.colorScheme, .light)
        let host = NSHostingView(rootView: settings)
        let frame = NSRect(x: 0, y: 0, width: 718, height: 440)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.contentView = nil }
        host.frame = frame
        host.wantsLayer = true
        var pictures: [Data] = []
        for (language, section) in [(AppLanguage.en, SettingsSection.general), (.ru, .general), (.ru, .appearance)] {
            localization.select(language)
            workspace.settings.section = section
            try await Task.sleep(for: .milliseconds(210))
            host.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            pictures.append(data)
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "public.png")
            attachment.name = "Settings-\(section.rawValue)-\(language.rawValue)"
            attachment.lifetime = .keepAlways
            add(attachment)
            XCTAssertEqual(host.bounds.size, frame.size)
        }
        XCTAssertNotEqual(pictures[0], pictures[1])
        XCTAssertNotEqual(pictures[1], pictures[2])
    }
}
