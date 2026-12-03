import Cocoa
import ServiceManagement

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let statusLine = NSMenuItem(title: "Starting…", action: nil, keyEquivalent: "")
    private let mail = MailBridge()
    private let drawer = Drawer()
    private let settings = SettingsWindow()
    private var apiKey: String? = Keychain.get()

    private var currentID: String?       // Message-IDs of the selected email(s)
    private var wantsDrawer = false      // selected email is foreign
    private var dismissedID: String?     // user closed the drawer for this email
    private let cache = TranslationCache()
    private var inFlight = Set<String>()     // cache keys currently being translated
    private var items: [DrawerItem] = []
    private var restoreFrame: NSRect?    // Mail's frame before we shrank it
    private var shrunkFrame: NSRect?     // the frame we gave it

    // MARK: Launch

    func applicationDidFinishLaunching(_ note: Notification) {
        setupMenu()
        handleTermSignal()
        drawer.onClose = { [weak self] in
            self?.dismissedID = self?.currentID
            self?.refreshVisibility()
        }
        Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.checkSelection() }
        Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in self?.followMailWindow() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.checkSelection() }

        drawer.onSwapSide = { [weak self] in self?.swapSide() }
        settings.currentKey = { [weak self] in self?.apiKey }
        settings.cacheStats = { [weak self] in self?.cache.stats() ?? (0, 0) }
        settings.onClearCache = { [weak self] in self?.cache.clear() ?? 0 }
        settings.statusText = { [weak self] in self?.statusLine.title ?? "" }
        settings.onSaveKey = { [weak self] key in
            self?.apiKey = key
            Keychain.set(key)
            self?.retryCurrent()
        }
        settings.onSettingsChanged = { [weak self] in
            guard let self else { return }
            self.restoreMailIfNeeded()
            self.drawer.updateSwapButton()
            self.drawer.hide()
            self.refreshVisibility()
        }
        if apiKey == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.settings.show() }
        }
    }

    func applicationWillTerminate(_ note: Notification) { restoreMailIfNeeded() }

    /// Also restore Mail's size if the app is stopped with a kill signal (e.g. `pkill`).
    private var termSource: DispatchSourceSignal?
    private func handleTermSignal() {
        signal(SIGTERM, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        src.setEventHandler { NSApp.terminate(nil) }
        src.resume()
        termSource = src
    }

    /// Opening the app again (Finder, Spotlight, Launchpad) shows the settings window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settings.show()
        return false
    }

    // MARK: Menu bar

    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "character.bubble",
                                           accessibilityDescription: "EDP Mail Translator")
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(statusLine)
        menu.addItem(.separator())

        let enabled = item("Translate Foreign Emails Automatically", #selector(toggleEnabled))
        enabled.state = Settings.enabled ? .on : .off
        menu.addItem(enabled)
        menu.addItem(item("Translate Selected Email Now", #selector(forceTranslate)))
        menu.addItem(.separator())
        menu.addItem(item(apiKey == nil ? "Set DeepL API Key…" : "Change DeepL API Key…", #selector(promptForKey)))

        let english = NSMenuItem(title: "English Variant", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (title, code) in [("American English", "EN-US"), ("British English", "EN-GB")] {
            let i = item(title, #selector(setTarget(_:)))
            i.representedObject = code
            i.state = Settings.target == code ? .on : .off
            sub.addItem(i)
        }
        english.submenu = sub
        menu.addItem(english)

        let login = item("Open at Login", #selector(toggleLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(item("Quit EDP Mail Translator", #selector(quit)))
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
        i.target = self
        return i
    }

    private func setStatus(_ s: String) { statusLine.title = s }

    @objc private func toggleEnabled() {
        Settings.enabled.toggle()
        refreshVisibility()
    }

    @objc private func setTarget(_ sender: NSMenuItem) {
        guard let code = sender.representedObject as? String else { return }
        Settings.target = code
        if wantsDrawer { handleSelection(force: false) }
    }

    @objc private func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            alert("Couldn't change Open at Login", error.localizedDescription)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func forceTranslate() {
        guard case .success(let key) = mail.selectionKey(), !key.isEmpty else {
            alert("No email selected", "Select an email in Mail first.")
            return
        }
        currentID = key
        dismissedID = nil
        handleSelection(force: true)
        NSRunningApplication.runningApplications(withBundleIdentifier: mailBundleID).first?.activate()
        refreshVisibility()
    }

    @objc private func promptForKey() { settings.show() }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }

    // MARK: Watching Mail

    private var mailIsFront: Bool {
        NSWorkspace.shared.frontmostApplication?.bundleIdentifier == mailBundleID
    }

    private func checkSelection() {
        defer { refreshVisibility() }
        guard Settings.enabled else { setStatus("Paused"); return }
        guard mail.isRunning else { setStatus("Waiting for Apple Mail"); return }
        guard mailIsFront else { return }

        switch mail.selectionKey() {
        case .failure(.notAuthorized):
            setStatus("⚠️ Allow Mail access: System Settings → Privacy & Security → Automation")
            wantsDrawer = false
        case .failure:
            break   // Mail busy or no viewer window; try again next tick
        case .success(let key):
            setStatus(apiKey == nil ? "⚠️ No DeepL API key set" : "Watching Apple Mail")
            if key.isEmpty {
                currentID = nil
                wantsDrawer = false
            } else if key != currentID {
                currentID = key
                handleSelection(force: false)
            }
        }
    }

    private func retryCurrent() {
        guard wantsDrawer, currentID != nil else { return }
        handleSelection(force: false)
    }

    /// Looks at every selected message (a conversation = several) and translates the foreign ones.
    private func handleSelection(force: Bool) {
        wantsDrawer = false
        items = []
        guard case .success(let messages) = mail.selectedMessages(), !messages.isEmpty else { return }
        let selection = currentID

        var newItems: [DrawerItem] = []
        for m in messages.sorted(by: { $0.date > $1.date }) {   // newest first, like Mail
            let detection = LanguageDetector.detect(subject: m.subject, body: m.body)
            guard detection != nil || force else { continue }    // English: skip
            var item = DrawerItem(messageID: m.messageID, sender: m.sender, date: m.date,
                                  languageName: detection?.name ?? "Unknown",
                                  originalSubject: m.subject, originalHTML: originalHTML(for: m))
            if let c = cache[cacheKey(m.messageID)] {
                item.translatedSubject = c.subject
                item.translatedHTML = c.html
                item.languageName = c.language
            }
            newItems.append(item)
        }
        guard !newItems.isEmpty else { return }
        wantsDrawer = true
        items = newItems

        guard let key = apiKey else {
            drawer.show(items: items, notice: "Add your DeepL API key: open EDP Mail Translator to enter it.")
            return
        }
        drawer.show(items: items)
        for item in items where item.translatedHTML == nil {
            translate(item, key: key, selection: selection)
        }
    }

    private func cacheKey(_ messageID: String) -> String { messageID + "|" + Settings.target }

    /// The email's real HTML (so links survive), falling back to Mail's plain text.
    private func originalHTML(for m: MailMessage) -> String {
        if m.size < 3_000_000, let source = mail.source(of: m), let html = MIME.html(fromSource: source) {
            let cleaned = HTMLPrep.clean(html)
            if !cleaned.isEmpty, cleaned.count < 60_000 { return cleaned }
        }
        return HTMLPrep.fromPlainText(String(m.body.prefix(40_000)))
    }

    private func translate(_ item: DrawerItem, key: String, selection: String?) {
        let ck = cacheKey(item.messageID)
        guard !inFlight.contains(ck) else { return }   // already being translated: don't pay twice
        inFlight.insert(ck)
        let hasSubject = !item.originalSubject.isEmpty
        let texts = (hasSubject ? [HTMLPrep.escape(item.originalSubject)] : []) + [item.originalHTML]
        DeepL.translate(texts, key: key, target: Settings.target) { [weak self] result in
            guard let self else { return }
            self.inFlight.remove(ck)
            let index = self.items.firstIndex { $0.messageID == item.messageID }
            switch result {
            case .success(let r):
                let language = r.source.isEmpty ? item.languageName : languageName(r.source)
                let entry = TranslationCache.Entry(subject: hasSubject ? r.texts[0] : "",
                                                   html: r.texts.last ?? "", language: language)
                self.cache[ck] = entry
                if let i = index {
                    self.items[i].translatedSubject = entry.subject
                    self.items[i].translatedHTML = entry.html
                    self.items[i].languageName = language
                }
            case .failure(let e):
                if let i = index { self.items[i].error = e.localizedDescription }
            }
            if index != nil { self.drawer.show(items: self.items) }
        }
    }

    // MARK: Drawer visibility & docking

    private func refreshVisibility() {
        let wanted = Settings.enabled && wantsDrawer && currentID != nil && dismissedID != currentID
        if !wanted { restoreMailIfNeeded() }      // English email selected / drawer closed: give space back
        guard wanted, mailIsFront, var frame = MailWindow.frontFrame() else {
            drawer.hide()                         // Mail in background: just hide, leave Mail as is
            return
        }
        if !drawer.isShown, Settings.resizeMail, shrunkFrame == nil, let f = makeRoom(for: frame) {
            frame = f
        }
        drawer.show(nextTo: frame)
    }

    /// Moves the drawer (and the space made for it) to the other side of Mail.
    private func swapSide() {
        Settings.side = Settings.side == "left" ? "right" : "left"
        drawer.updateSwapButton()
        guard let current = MailWindow.frontFrame() else { return }

        // Start from Mail's original size if we had shrunk it and it hasn't been changed since.
        var base = current
        let original = restoreFrame
        if let original, let shrunk = shrunkFrame,
           abs(current.minX - shrunk.minX) < 4, abs(current.maxX - shrunk.maxX) < 4 {
            base = original
        }
        restoreFrame = nil
        shrunkFrame = nil

        var frame = base
        if Settings.resizeMail, let f = makeRoom(for: base) {
            frame = f
            restoreFrame = base
        } else if base != current {
            MailWindow.setFrame(base)   // room on the new side already: give Mail its full size back
        }
        drawer.place(nextTo: frame)
    }

    /// Shrinks Mail so the drawer fits beside it on the chosen side. Returns the new frame, or nil to overlay.
    private func makeRoom(for mailFrame: NSRect) -> NSRect? {
        let w = Drawer.width
        guard let area = MailWindow.screen(for: mailFrame)?.visibleFrame else { return nil }
        var target = mailFrame
        if Settings.side == "left" {
            guard mailFrame.minX - w < area.minX - 1 else { return nil }      // already room
            target.origin.x = area.minX + w
            target.size.width = min(mailFrame.maxX, area.maxX) - target.minX
        } else {
            guard mailFrame.maxX + w > area.maxX + 1 else { return nil }
            target.origin.x = max(mailFrame.minX, area.minX)
            target.size.width = area.maxX - w - target.minX
        }
        guard target.width >= 700, MailWindow.setFrame(target) else { return nil }  // too narrow / full screen
        restoreFrame = mailFrame
        shrunkFrame = target
        return target
    }

    /// Puts Mail back to its previous size, unless you've moved or resized it yourself since.
    private func restoreMailIfNeeded() {
        guard let restore = restoreFrame, let shrunk = shrunkFrame else { return }
        restoreFrame = nil
        shrunkFrame = nil
        guard mail.isRunning, let now = MailWindow.frontFrame(),
              abs(now.minX - shrunk.minX) < 4, abs(now.maxX - shrunk.maxX) < 4,
              abs(now.minY - shrunk.minY) < 4, abs(now.maxY - shrunk.maxY) < 4 else { return }
        MailWindow.setFrame(restore)
    }

    private func followMailWindow() {
        guard drawer.isShown else { return }
        if let frame = MailWindow.frontFrame() { drawer.place(nextTo: frame) } else { drawer.hide() }
    }
}
