import XCTest
import Observation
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
        func checkAppearanceSearch() {
            let settings = SettingsViewModel()
            for query in [tr("Theme"), "Liquid Glass"] {
                settings.query = query
                XCTAssertEqual(settings.current, .appearance, query)
            }
        }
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
        checkAppearanceSearch()
        XCTAssertTrue(SettingsSection.general.matches("english"))
        XCTAssertTrue(SettingsSection.terminal.matches("Размер шрифта"))
        XCTAssertTrue(SettingsSection.monitoring.matches("закрытии окна"))
        XCTAssertTrue(SettingsSection.monitoring.matches("трей"))
        XCTAssertTrue(SettingsSection.security.matches("touch id"))
        XCTAssertFalse(SettingsSection.monitoring.matches("touch id"))
        let changed = expectation(description: "Settings title observes language changes")
        let title = withObservationTracking {
            SettingsSection.general.title
        } onChange: {
            changed.fulfill()
        }
        XCTAssertEqual(title, "Основные")
        localization.select(.en)
        wait(for: [changed], timeout: 1)
        XCTAssertEqual(SettingsSection.general.title, "General")
        XCTAssertEqual(Page.dashboard.title, "Overview")
        XCTAssertEqual(DockerSection.volumes.title, "Volumes")
        XCTAssertEqual(Format.cores(1), "1 core")
        XCTAssertEqual(Format.cores(21), "21 cores")
        XCTAssertEqual(Format.uptime(90_120), "1 day, 1 hour, 2 minutes")
        XCTAssertEqual(Format.rate(1536), "1.5 KB/s")
        XCTAssertTrue(SettingsSection.general.matches("Русский"))
        XCTAssertTrue(SettingsSection.monitoring.matches("refresh"))
        XCTAssertTrue(SettingsSection.monitoring.matches("Dock"))
        checkAppearanceSearch()
        XCTAssertFalse(SettingsSection.sidebar.matches("SSH Keys"))
        XCTAssertEqual(Preferences.interval(-1), 3)
        XCTAssertEqual(Preferences.fontSize(0), 13)
    }
}
