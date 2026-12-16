import Foundation

/// Languages the app speaks. The system picks one by its own rules, or the owner does in settings (ADR-0018).
public enum AppLanguage: String, CaseIterable, Sendable {
    case en, ru

    /// The language this process shows, English when the system prefers one Earshot doesn't have.
    public static var current: AppLanguage {
        Bundle.module.preferredLocalizations.first.flatMap(AppLanguage.init) ?? .en
    }

    /// The choice this launch started with.
    public static let atLaunch = chosen

    /// The owner's choice in settings, nil for the system's language. It lives in the app's own `AppleLanguages`,
    /// the same key System Settings → Language & Region → Applications writes, and applies from the next launch.
    public static var chosen: AppLanguage? {
        get {
            guard let domain = Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain(forName:)),
                let first = (domain["AppleLanguages"] as? [String])?.first
            else { return nil }
            return allCases.first { first == $0.rawValue || first.hasPrefix($0.rawValue + "-") }
        }
        set {
            if let newValue {
                UserDefaults.standard.set([newValue.rawValue], forKey: "AppleLanguages")
            } else {
                UserDefaults.standard.removeObject(forKey: "AppleLanguages")
            }
        }
    }
}

/// A string of this package from Resources/<language>.lproj.
func localized(_ key: String.LocalizationValue) -> String {
    String(localized: key, bundle: .module)
}
