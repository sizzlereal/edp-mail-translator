import Cocoa
import ServiceManagement

/// Settings window shown whenever the app is opened (the menu bar icon can be hidden by the notch).
final class SettingsWindow: NSObject, NSWindowDelegate {
    private let window: NSWindow
    private let statusLabel = NSTextField(wrappingLabelWithString: "")
    private let keyField = NSSecureTextField()
    private let keyResult = NSTextField(wrappingLabelWithString: "")
    private let enabledBox = NSButton(checkboxWithTitle: "Translate foreign emails automatically", target: nil, action: nil)
    private let loginBox = NSButton(checkboxWithTitle: "Open at login", target: nil, action: nil)
    private let variant = NSPopUpButton()
    private let sidePopup = NSPopUpButton()
    private let resizeBox = NSButton(checkboxWithTitle: "Make room by resizing the Mail window", target: nil, action: nil)

    var currentKey: () -> String? = { nil }
    var statusText: () -> String = { "" }
    var onSaveKey: (String) -> Void = { _ in }
    var onSettingsChanged: () -> Void = {}
    var cacheStats: () -> (count: Int, bytes: Int) = { (0, 0) }
    var onClearCache: () -> Int = { 0 }
    private let cacheLabel = NSTextField(labelWithString: "")
    private let clearButton = NSButton(title: "Clear saved translations", target: nil, action: nil)

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 580),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "EDP Mail Translator"
        window.isReleasedWhenClosed = false
        window.delegate = self
        build()
    }

    private func build() {
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 44).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 44).isActive = true
        let title = NSTextField(labelWithString: "EDP Mail Translator")
        title.font = .boldSystemFont(ofSize: 17)
        let subtitle = NSTextField(wrappingLabelWithString:
            "A drawer opens beside Apple Mail when you select an email that isn't in English.")
        subtitle.textColor = .secondaryLabelColor
        let titleCol = NSStackView(views: [title, subtitle])
        titleCol.orientation = .vertical
        titleCol.alignment = .leading
        titleCol.spacing = 2
        let top = NSStackView(views: [icon, titleCol])
        top.alignment = .top
        top.spacing = 12

        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)

        let keyLabel = NSTextField(labelWithString: "DeepL API key")
        keyLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        keyField.placeholderString = "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx:fx"
        let save = NSButton(title: "Save & Test", target: self, action: #selector(saveKey))
        save.keyEquivalent = "\r"
        let keyRow = NSStackView(views: [keyField, save])
        keyRow.spacing = 8
        let help = NSButton(title: "No key yet? Get a free DeepL key…", target: self, action: #selector(openDeepL))
        help.isBordered = false
        help.contentTintColor = .linkColor
        let steps = NSTextField(wrappingLabelWithString:
            "1. Sign up for the free Developer plan (DeepL API).\n2. Open your DeepL account → API Keys tab.\n3. Copy the key and paste it above.\nDeepL may keep text sent on its free plan to improve its service; paid plans don't. Use a paid plan for confidential mail.")
        steps.font = .systemFont(ofSize: 11)
        steps.textColor = .secondaryLabelColor
        let helpCol = NSStackView(views: [help, steps])
        helpCol.orientation = .vertical
        helpCol.alignment = .leading
        helpCol.spacing = 2
        keyResult.font = .systemFont(ofSize: 11)
        keyResult.textColor = .secondaryLabelColor

        enabledBox.target = self; enabledBox.action = #selector(changed)
        loginBox.target = self; loginBox.action = #selector(toggleLogin)
        variant.addItems(withTitles: ["American English", "British English"])
        variant.target = self; variant.action = #selector(changed)
        let variantRow = NSStackView(views: [NSTextField(labelWithString: "Translate into:"), variant])
        sidePopup.addItems(withTitles: ["Right of Mail", "Left of Mail"])
        sidePopup.target = self; sidePopup.action = #selector(changed)
        let sideRow = NSStackView(views: [NSTextField(labelWithString: "Attach drawer:"), sidePopup])
        resizeBox.target = self; resizeBox.action = #selector(changed)

        let quit = NSButton(title: "Quit EDP Mail Translator", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        let hint = NSTextField(wrappingLabelWithString: "Open EDP Mail Translator again any time to get back to this window.")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .tertiaryLabelColor
        let coffee = NSButton(title: "☕ Buy me a coffee", target: self, action: #selector(openCoffee))
        let edp = NSButton(title: "Made by Euro Digital Partners", target: self, action: #selector(openEDP))
        [coffee, edp].forEach { $0.bezelStyle = .inline; $0.isBordered = false; $0.contentTintColor = .controlAccentColor }
        clearButton.target = self; clearButton.action = #selector(clearCache)
        cacheLabel.font = .systemFont(ofSize: 11)
        cacheLabel.textColor = .secondaryLabelColor
        let cacheRow = NSStackView(views: [clearButton, cacheLabel])
        cacheRow.spacing = 10
        cacheRow.alignment = .centerY
        let links = NSStackView(views: [coffee, edp])
        links.spacing = 16
        let bottom = NSStackView(views: [hint, quit])
        bottom.alignment = .centerY

        let root = NSStackView(views: [top, statusLabel, keyLabel, keyRow, keyResult, helpCol,
                                       enabledBox, variantRow, sideRow, resizeBox, loginBox, cacheRow, links, bottom])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.setCustomSpacing(16, after: top)
        root.setCustomSpacing(16, after: statusLabel)
        root.setCustomSpacing(16, after: helpCol)
        root.setCustomSpacing(14, after: loginBox)
        root.setCustomSpacing(18, after: cacheRow)
        root.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        root.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.widthAnchor.constraint(equalToConstant: 460),
        ])
        for v in [top, statusLabel, keyRow, keyResult, helpCol, bottom] as [NSView] {
            v.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -40).isActive = true
        }
        window.contentView = content
    }

    func show() {
        refresh()
        NSApp.setActivationPolicy(.regular)   // appear in Dock / ⌘-Tab while the window is open
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func refresh() {
        statusLabel.stringValue = "Status: " + statusText()
        keyField.stringValue = currentKey() ?? ""
        enabledBox.state = Settings.enabled ? .on : .off
        loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off
        refreshCacheLabel()
        variant.selectItem(at: Settings.target == "EN-GB" ? 1 : 0)
        sidePopup.selectItem(at: Settings.side == "left" ? 1 : 0)
        resizeBox.state = Settings.resizeMail ? .on : .off
    }

    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    private func refreshCacheLabel() {
        let st = cacheStats()
        let size = ByteCountFormatter.string(fromByteCount: Int64(st.bytes), countStyle: .file)
        cacheLabel.stringValue = st.count == 0 ? "Nothing saved" : "\(st.count) saved (\(size))"
    }

    @objc private func clearCache() {
        let n = onClearCache()
        cacheLabel.stringValue = n == 0 ? "Nothing to clear" : "Cleared \(n). Emails will be translated again when opened."
    }

    @objc private func openDeepL() {
        NSWorkspace.shared.open(URL(string: "https://www.deepl.com/pro-api")!)
    }

    @objc private func openCoffee() {
        NSWorkspace.shared.open(URL(string: "https://www.buymeacoffee.com/actorshelper")!)
    }

    @objc private func openEDP() {
        NSWorkspace.shared.open(URL(string: "https://www.eurodigitalpartners.com/training/?utm_source=mailtranslator&utm_medium=app&utm_campaign=training")!)
    }

    @objc private func changed() {
        Settings.enabled = enabledBox.state == .on
        Settings.target = variant.indexOfSelectedItem == 1 ? "EN-GB" : "EN-US"
        Settings.side = sidePopup.indexOfSelectedItem == 1 ? "left" : "right"
        Settings.resizeMail = resizeBox.state == .on
        onSettingsChanged()
    }

    @objc private func toggleLogin() {
        do {
            if loginBox.state == .on { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            keyResult.stringValue = "Couldn't change Open at Login: \(error.localizedDescription)"
            keyResult.textColor = .systemOrange
        }
        loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func saveKey() {
        let key = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        onSaveKey(key)
        keyResult.textColor = .secondaryLabelColor
        keyResult.stringValue = "Checking key with DeepL…"
        DeepL.usage(key: key) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let u):
                self.keyResult.textColor = .systemGreen
                self.keyResult.stringValue = "✓ Key works: \(u.used.formatted()) of \(u.limit.formatted()) characters used this period. You can close this window."
            case .failure(let e):
                self.keyResult.textColor = .systemRed
                self.keyResult.stringValue = e.localizedDescription
            }
            self.refresh()
        }
    }
}
