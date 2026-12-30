import Foundation

/// Pages for checking browser features by hand, offered in the ⋯ menu of
/// tester builds only. The menu is compiled in for Debug builds and for
/// builds made with `SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) TESTER_MENU'`;
/// a normal Release or App Store build leaves it out. (An app can't tell
/// internal TestFlight from App Review at run time, so this is decided when
/// the build is made.)
enum TesterSites {
    struct Site: Equatable {
        let title: String
        let detail: String
        let url: URL
    }

    static let all: [Site] = [
        ("Typed input (prompt)", "JavaScript alert, confirm and prompt dialogs", "https://the-internet.herokuapp.com/javascript_alerts"),
        ("New-tab link", "A target=_blank link: opens in place, with Close", "https://the-internet.herokuapp.com/windows"),
        ("Scripted pop-up", "window.open() pop-ups: sheet with Open menu", "https://practice-automation.com/window-operations/"),
        ("Microphone, site 1", "Asks on load: answer is remembered for this site", "https://webrtc.github.io/samples/src/content/getusermedia/audio/"),
        ("Microphone, site 2", "A different site asks again", "https://mdn.github.io/dom-examples/media/web-dictaphone/"),
    ].compactMap { title, detail, url in URL(string: url).map { Site(title: title, detail: detail, url: $0) } }

    static var isEnabled: Bool {
        #if DEBUG || TESTER_MENU
        true
        #else
        false
        #endif
    }
}
