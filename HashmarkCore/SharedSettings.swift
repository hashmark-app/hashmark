import Foundation

/// Settings shared between the app and its Quick Look extension through an app group.
///
/// The app group identifier is read from the bundle's `HashmarkAppGroup` Info.plist key.
/// When the value is team-prefixed (ten uppercase alphanumerics followed by a dot), a
/// shared `UserDefaults(suiteName:)` is used. Ad-hoc signed builds have no team prefix,
/// so they fall back to `UserDefaults.standard` to avoid an unauthorized group container
/// permission alert on macOS 15.
public final class SharedSettings {

    public static let shared = SharedSettings()

    private let defaults: UserDefaults

    private static let teamPrefixPattern = try! NSRegularExpression(pattern: #"^[A-Z0-9]{10}\."#)

    public init(defaults: UserDefaults? = nil) {
        if let injected = defaults {
            self.defaults = injected
            return
        }
        let resolved: UserDefaults
        if let groupID = Bundle.main.object(forInfoDictionaryKey: "HashmarkAppGroup") as? String,
           Self.isTeamPrefixed(groupID),
           let shared = UserDefaults(suiteName: groupID) {
            resolved = shared
        } else {
            resolved = .standard
        }
        self.defaults = resolved
    }

    static func isTeamPrefixed(_ identifier: String) -> Bool {
        teamPrefixPattern.firstMatch(in: identifier,
                                      range: NSRange(location: 0, length: min(identifier.count, 20))) != nil
    }

    public var showFrontMatter: Bool {
        get { defaults.bool(forKey: "ShowFrontMatter") }
        set { defaults.set(newValue, forKey: "ShowFrontMatter") }
    }
}
