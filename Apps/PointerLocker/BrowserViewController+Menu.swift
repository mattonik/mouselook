import UIKit
import WebKit

/// The ⋯ button in the bottom-left corner and its menu.
extension BrowserViewController {
    func setUpMenuButton() {
        // A dark disc behind a white glyph: visible on light and dark pages alike.
        menuButton.setImage(UIImage(systemName: "ellipsis"), for: .normal)
        menuButton.tintColor = .white
        menuButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        menuButton.layer.cornerRadius = 18
        menuButton.layer.borderWidth = 1
        menuButton.layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
        menuButton.alpha = Self.menuButtonAlpha
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.menuItems() ?? [])
        }])
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(menuButton)
        NSLayoutConstraint.activate([
            menuButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            menuButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),
            menuButton.widthAnchor.constraint(equalToConstant: 36),
            menuButton.heightAnchor.constraint(equalToConstant: 36),
        ])
    }

    static let menuButtonAlpha: CGFloat = 0.85

    /// "Close" pill at the top left, for a page a new-tab link replaced the
    /// current one with. Tapping it goes back to where the link was clicked.
    func setUpCloseTabButton() {
        var config = UIButton.Configuration.filled()
        config.title = "Close"
        config.image = UIImage(systemName: "xmark")
        config.imagePadding = 6
        config.cornerStyle = .capsule
        config.baseBackgroundColor = UIColor.black.withAlphaComponent(0.65)
        config.baseForegroundColor = .white
        closeTabButton.configuration = config
        closeTabButton.alpha = 0
        closeTabButton.addAction(UIAction { [weak self] _ in
            guard let self, let origin = self.newTabOrigin else { return }
            self.hideCloseTab()
            self.webView.go(to: origin)
        }, for: .touchUpInside)
        closeTabButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(closeTabButton)
        NSLayoutConstraint.activate([
            closeTabButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 12),
            closeTabButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
    }

    func showCloseTab(returningTo origin: WKBackForwardListItem?) {
        guard let origin else { return }
        newTabOrigin = origin
        UIView.animate(withDuration: 0.2) { self.closeTabButton.alpha = 1 }
    }

    func hideCloseTab() {
        newTabOrigin = nil
        UIView.animate(withDuration: 0.2) { self.closeTabButton.alpha = 0 }
    }

    private func menuItems() -> [UIMenuElement] {
        let navigation = UIMenu(options: .displayInline, children: [
            UIAction(title: "Back", image: UIImage(systemName: "chevron.backward"),
                     attributes: webView.canGoBack ? [] : .disabled) { [weak self] _ in self?.webView.goBack() },
            UIAction(title: "Reload", image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in self?.webView.reload() },
            UIAction(title: "Home", image: UIImage(systemName: "house")) { [weak self] _ in
                self?.loadPage(Settings.homeURL)
            },
            UIAction(title: "Open URL…", image: UIImage(systemName: "link")) { [weak self] _ in self?.promptForURL() },
        ])
        let settings = UIAction(title: "Settings…", image: UIImage(systemName: "gearshape")) { [weak self] _ in
            self?.showSettings()
        }
        return [servicesSection(), navigation, testSitesMenu(), settings].compactMap { $0 }
    }

    /// Tester builds only (see TesterSites): pages for trying features by hand.
    private func testSitesMenu() -> UIMenu? {
        guard TesterSites.isEnabled else { return nil }
        let actions = TesterSites.all.map { site in
            UIAction(title: site.title, subtitle: site.detail, image: UIImage(systemName: "testtube.2")) { [weak self] _ in
                self?.loadPage(site.url)
            }
        }
        return UIMenu(title: "Test sites", image: UIImage(systemName: "wrench.and.screwdriver"), children: actions)
    }

    /// Switch between services straight from the menu (no chooser, no Get
    /// ready); the current one is checked. A running game is confirmed first.
    private func servicesSection() -> UIMenu? {
        let entries = ServiceSwitch.menuEntries(current: Settings.serviceID)
        guard !entries.isEmpty else { return nil }
        let actions = entries.map { entry in
            UIAction(title: entry.name, subtitle: entry.subtitle, image: UIImage(systemName: entry.symbol),
                     state: entry.isCurrent ? .on : .off) { [weak self] _ in
                guard !entry.isCurrent, let profile = ServiceProfile.profile(id: entry.id) else { return }
                self?.root?.switchTo(profile)
            }
        }
        return UIMenu(options: .displayInline, children: actions)
    }

    func promptForURL() {
        let alert = UIAlertController(title: "Open URL", message: nil, preferredStyle: .alert)
        alert.addTextField { field in
            field.text = self.webView.url?.absoluteString ?? Settings.homeURL.absoluteString
            if field.text == "about:blank" { field.text = "" }
            field.placeholder = "example.com"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
            field.returnKeyType = .go
        }
        let open: () -> Void = { [weak self] in
            guard let url = Self.normalizedURL(alert.textFields?.first?.text) else { return }
            // "Any website" has no home of its own: the page opened is it.
            if ServiceProfile.current.id == ServiceProfile.generic.id { Settings.homeURL = url }
            self?.loadPage(url)
        }
        // Return on the keyboard does what the Open button does.
        alert.textFields?.first?.addAction(UIAction { [weak alert] _ in
            alert?.dismiss(animated: true, completion: open)
        }, for: .primaryActionTriggered)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Open", style: .default) { _ in open() })
        alert.addAction(UIAlertAction(title: "Open and set as Home", style: .default) { [weak self] _ in
            guard let url = Self.normalizedURL(alert.textFields?.first?.text) else { return }
            Settings.homeURL = url
            self?.loadPage(url)
        })
        present(alert, animated: true)
    }

    /// "example.com" → https://example.com; empty → nil.
    static func normalizedURL(_ text: String?) -> URL? {
        guard var text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if !text.contains("://") { text = "https://" + text }
        return URL(string: text)
    }
}
