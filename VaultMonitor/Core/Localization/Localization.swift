import Foundation
import Observation
import Synchronization

enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system, ru, en
    var id: String { rawValue }
    static let preferenceKey = "interfaceLanguage"

    static func saved(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: preferenceKey).flatMap(Self.init(rawValue:)) ?? .system
    }

    func resolved(preferred: [String] = Locale.preferredLanguages) -> Self {
        guard self == .system else { return self }
        for identifier in preferred {
            switch Locale(identifier: identifier).language.languageCode?.identifier {
            case "ru": return .ru
            case "en": return .en
            default: continue
            }
        }
        return .en
    }

    var nativeName: String {
        switch self {
        case .ru: "Русский"
        case .en: "English"
        case .system: tr("System Language")
        }
    }
}

/// A selection is observed from SwiftUI and can also be read by background SSH
/// tasks. Switching bundles leaves the workspace, its sheets and all PTYs intact.
final class Localization: Observable, Sendable {
    static let shared = Localization(language: .saved())

    struct Selection: Sendable {
        let language: AppLanguage
        let resolved: AppLanguage
        let locale: Locale
        let bundle: Bundle

        init(_ language: AppLanguage) {
            self.language = language
            resolved = language.resolved()
            locale = Locale(identifier: resolved == .ru ? "ru_RU" : "en_US")
            bundle = Bundle.main.url(forResource: resolved.rawValue, withExtension: "lproj")
                .flatMap(Bundle.init(url:)) ?? .main
        }
    }

    private let registrar = ObservationRegistrar()
    private let state: Mutex<Selection>

    init(language: AppLanguage) {
        state = Mutex(Selection(language))
    }

    var selection: Selection {
        registrar.access(self, keyPath: \.selection)
        return state.withLock { $0 }
    }

    @MainActor func select(_ language: AppLanguage) {
        let next = Selection(language)
        let old = selection
        guard old.language != language || old.resolved != next.resolved else { return }
        registrar.withMutation(of: self, keyPath: \.selection) {
            state.withLock { $0 = next }
        }
    }

    @MainActor func save(_ language: AppLanguage, in defaults: UserDefaults = .standard) {
        defaults.set(language.rawValue, forKey: AppLanguage.preferenceKey)
        select(language)
    }

    func text(_ key: String.LocalizationValue) -> String {
        let current = selection
        return String(localized: key, bundle: current.bundle, locale: current.locale)
    }
}

/// The argument type keeps interpolated server-supplied values separate from the
/// catalog key. Never look up a hostname, a command or log contents as a key.
func tr(_ key: String.LocalizationValue) -> String {
    Localization.shared.text(key)
}
