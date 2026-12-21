import UIKit

extension ServiceProfile {
    /// A page bundled in the app (Resources/demo.html) that uses the pointer
    /// lock API. Needs no account, so the mouse lock can be tried, and
    /// reviewed, without signing in anywhere.
    static let demo = ServiceProfile(
        id: "demo",
        name: "Mouselook demo",
        homeURL: Bundle.main.url(forResource: "demo", withExtension: "html") ?? URL(string: "about:blank")!,
        identity: .webKitDefault,
        sessionPhaseScript: "0",
        tagline: "Try the mouse lock first. No account needed.",
        artwork: ServiceArtwork(
            symbol: "cursorarrow.motionlines",
            colors: (UIColor(red: 0.20, green: 0.50, blue: 0.95, alpha: 1), UIColor(red: 0.05, green: 0.10, blue: 0.25, alpha: 1))
        ),
        setupTips: [],
        wording: ServiceWording(
            mouseNeeded: "The demo needs a mouse or trackpad. Touch alone won't lock the pointer.",
            mouseTest: "Move it and watch the check mark. If it reacts, the demo can see the mouse too.",
            keyboardReady: "Ready.",
            lockReady: "The pointer can lock to the demo page.",
            release: "Hold Esc, press ⌘ + ., or tap the screen with three fingers.",
            start: "Open the demo"
        ),
        category: .create,
        healthChecks: [],
        listedApart: true
    )
}
