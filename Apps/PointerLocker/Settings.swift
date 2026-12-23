import Foundation

/// User-tunable options, persisted in UserDefaults.
enum Settings {
    static let sensitivityPresets: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    static var defaults = UserDefaults.standard

    /// The streaming service the user chose (ServiceProfile.id); nil until
    /// they finish onboarding.
    static var serviceID: String? {
        get { defaults.string(forKey: "serviceID") }
        set { defaults.set(newValue, forKey: "serviceID") }
    }

    /// Start page: the service's own unless changed ("Open and set as Home"),
    /// remembered per service.
    static var homeURL: URL {
        get { defaults.url(forKey: "homeURL.\(ServiceProfile.current.id)") ?? ServiceProfile.current.homeURL }
        set { defaults.set(newValue, forKey: "homeURL.\(ServiceProfile.current.id)") }
    }

    /// The last page of a service the user was on, so switching back (or
    /// relaunching) reopens it. Only pages on the service's own site count:
    /// a sign-in page or an outside link isn't reopened.
    static func rememberPage(_ url: URL, for profile: ServiceProfile) {
        guard let host = url.host?.lowercased(), host == profile.homeURL.host?.lowercased() else { return }
        defaults.set(url, forKey: "lastPage.\(profile.id)")
    }

    static func lastPage(for profile: ServiceProfile) -> URL? {
        defaults.url(forKey: "lastPage.\(profile.id)")
    }

    /// Where the current service opens: its last page, else its home.
    static var startPage: URL {
        lastPage(for: .current) ?? homeURL
    }

    /// Multiplier applied to raw GCMouse deltas: always one of the presets,
    /// so the Settings picker shows what's in effect.
    static var sensitivity: Double {
        get { nearestSensitivityPreset(to: defaults.object(forKey: "sensitivity") as? Double ?? 1.0) }
        set { defaults.set(newValue, forKey: "sensitivity") }
    }

    static func nearestSensitivityPreset(to value: Double) -> Double {
        sensitivityPresets.min { abs($0 - value) < abs($1 - value) } ?? 1.0
    }

    /// GameController reports +Y as "up"; the DOM wants +Y as "down", so the
    /// bridge flips it. If vertical look is inverted on your device, toggle this.
    static var invertY: Bool {
        get { defaults.bool(forKey: "invertY") }
        set { defaults.set(newValue, forKey: "invertY") }
    }

    /// Present the service's browser identity (ServiceProfile.identity), e.g.
    /// a Mac for GeForce NOW. Stored under its original key, "spoofDesktop".
    static var useServiceIdentity: Bool {
        get { defaults.object(forKey: "spoofDesktop") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "spoofDesktop") }
    }

    /// Whether pages may use the microphone. `.ask` shows the app's own prompt
    /// once per site and remembers the answer for that site, instead of WebKit
    /// asking every session.
    static var microphone: MicrophoneAccess {
        get { defaults.string(forKey: "microphone").flatMap(MicrophoneAccess.init) ?? .ask }
        set { defaults.set(newValue.rawValue, forKey: "microphone") }
    }

    /// Per-site microphone answers given at the "Ask" prompt, keyed by host.
    static func microphoneAnswer(for host: String) -> Bool? {
        (defaults.dictionary(forKey: "microphoneSites") as? [String: Bool])?[host.lowercased()]
    }

    static func setMicrophoneAnswer(_ allowed: Bool, for host: String) {
        var sites = defaults.dictionary(forKey: "microphoneSites") as? [String: Bool] ?? [:]
        sites[host.lowercased()] = allowed
        defaults.set(sites, forKey: "microphoneSites")
    }

    /// Forget every remembered site answer, so "Ask" prompts again.
    static func clearMicrophoneAnswers() {
        defaults.removeObject(forKey: "microphoneSites")
    }

    /// Show the debug overlay (lock state, input, stream stats).
    static var debugHUD: Bool {
        get { defaults.bool(forKey: "debugHUD") }
        set { defaults.set(newValue, forKey: "debugHUD") }
    }
}

enum MicrophoneAccess: String, CaseIterable {
    case ask, allow, deny

    var title: String {
        switch self {
        case .ask: "Ask"
        case .allow: "Allow"
        case .deny: "Don't Allow"
        }
    }
}
