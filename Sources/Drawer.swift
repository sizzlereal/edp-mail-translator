import Cocoa
import WebKit

/// One email shown in the drawer (a conversation can contain several).
struct DrawerItem {
    let messageID: String
    let sender: String
    let date: Date
    var languageName: String
    let originalSubject: String
    let originalHTML: String
    var translatedSubject: String?
    var translatedHTML: String?
    var error: String?
}

final class DrawerPanel: NSPanel {
    override var canBecomeKey: Bool { true }   // allow selecting / copying text
    override var canBecomeMain: Bool { false }
}

/// Floating panel that docks to the side of the Mail window.
final class Drawer: NSObject, WKNavigationDelegate {
    static let width: CGFloat = 400

    let panel: DrawerPanel
    var onClose: (() -> Void)?
    var onSwapSide: (() -> Void)?
    private let swapButton = NSButton()
    private(set) var isShown = false

    private let header = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()
    private let web: WKWebView
    private let toggleButton = NSButton(title: "Show Original", target: nil, action: nil)
    private let copyButton = NSButton(title: "Copy", target: nil, action: nil)

    private var items: [DrawerItem] = []
    private var showingOriginal = false
    private var lastHTML = ""

    override init() {
        panel = DrawerPanel(contentRect: NSRect(x: 0, y: 0, width: Drawer.width, height: 600),
                            styleMask: [.titled, .nonactivatingPanel, .fullSizeContentView],
                            backing: .buffered, defer: false)
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: .zero, configuration: config)
        super.init()
        configurePanel()
        buildUI()
    }

    private func configurePanel() {
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].forEach {
            panel.standardWindowButton($0)?.isHidden = true
        }
        panel.isMovable = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.alphaValue = 0
    }

    private func buildUI() {
        let bg = NSVisualEffectView()
        bg.material = .sidebar
        bg.blendingMode = .behindWindow
        bg.state = .active
        panel.contentView = bg

        header.font = .boldSystemFont(ofSize: 13)
        header.lineBreakMode = .byTruncatingTail
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byWordWrapping
        status.maximumNumberOfLines = 3
        status.preferredMaxLayoutWidth = Drawer.width - 60
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let close = NSButton(image: NSImage(systemSymbolName: "xmark.circle.fill",
                                            accessibilityDescription: "Hide for this email")!,
                             target: self, action: #selector(closeTapped))
        close.isBordered = false
        close.contentTintColor = .tertiaryLabelColor
        close.toolTip = "Hide for this email"

        let icon = NSImageView(image: NSImage(systemSymbolName: "character.bubble",
                                              accessibilityDescription: nil)!)
        icon.contentTintColor = .controlAccentColor

        swapButton.isBordered = false
        swapButton.target = self
        swapButton.action = #selector(swapTapped)
        swapButton.contentTintColor = .secondaryLabelColor
        updateSwapButton()

        let titleRow = NSStackView(views: [icon, header, NSView(), swapButton, close])
        titleRow.spacing = 6
        let statusRow = NSStackView(views: [spinner, status])
        statusRow.spacing = 6
        statusRow.alignment = .top

        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")

        toggleButton.target = self
        toggleButton.action = #selector(toggleTapped)
        toggleButton.bezelStyle = .rounded
        copyButton.target = self
        copyButton.action = #selector(copyTapped)
        copyButton.bezelStyle = .rounded
        let buttons = NSStackView(views: [toggleButton, NSView(), copyButton])

        let divider = NSBox(); divider.boxType = .separator
        let root = NSStackView(views: [titleRow, statusRow, divider, web, buttons])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.translatesAutoresizingMaskIntoConstraints = false
        bg.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: bg.topAnchor, constant: 30),
            root.bottomAnchor.constraint(equalTo: bg.bottomAnchor, constant: -14),
            root.leadingAnchor.constraint(equalTo: bg.leadingAnchor, constant: 14),
            root.trailingAnchor.constraint(equalTo: bg.trailingAnchor, constant: -14),
        ])
        for v in [titleRow, statusRow, divider, web, buttons] {
            v.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        }
        web.setContentHuggingPriority(.defaultLow, for: .vertical)
    }

    // MARK: Content

    /// Show (or update) the foreign emails of the current selection.
    func show(items newItems: [DrawerItem], notice: String? = nil) {
        let selectionChanged = newItems.map(\.messageID) != items.map(\.messageID)
        items = newItems
        if selectionChanged { showingOriginal = false }

        let languages = Array(Set(items.map(\.languageName))).sorted()
        header.stringValue = "\(languages.joined(separator: ", ")) → English"

        let pending = items.contains { $0.translatedHTML == nil && $0.error == nil }
        let errors = items.compactMap(\.error)
        if let notice {
            setStatus(notice, busy: false, warn: true)
        } else if let e = errors.first {
            setStatus(e, busy: false, warn: true)
        } else if pending {
            setStatus("Translating with DeepL…", busy: true, warn: false)
        } else {
            let n = items.count
            setStatus(n == 1 ? "Translated by DeepL" : "\(n) messages in this conversation translated by DeepL",
                      busy: false, warn: false)
        }
        toggleButton.isHidden = items.allSatisfy { $0.translatedHTML == nil }
        toggleButton.title = showingOriginal ? "Show Translation" : "Show Original"
        render(scrollToTop: selectionChanged)
    }

    private func setStatus(_ s: String, busy: Bool, warn: Bool) {
        status.stringValue = s
        status.textColor = warn ? .systemOrange : .secondaryLabelColor
        busy ? spinner.startAnimation(nil) : spinner.stopAnimation(nil)
    }

    private func render(scrollToTop: Bool) {
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .short
        var body = ""
        for item in items {
            let useOriginal = showingOriginal || item.translatedHTML == nil
            let subject = useOriginal ? HTMLPrep.escape(item.originalSubject) : (item.translatedSubject ?? "")
            let html = useOriginal ? item.originalHTML : (item.translatedHTML ?? "")
            let label = useOriginal
                ? (item.translatedHTML == nil && !showingOriginal ? "original · translating…" : "original")
                : "translated from \(item.languageName)"
            body += """
            <section class="\(useOriginal && !showingOriginal ? "pending" : "")">
              <div class="meta">\(HTMLPrep.escape(item.sender)) · \(df.string(from: item.date)) · <span class="tag">\(label)</span></div>
              <h1>\(subject)</h1>
              <div class="body">\(html)</div>
            </section>
            """
        }
        let page = """
        <!doctype html><html><head><meta charset="utf-8"><style>
        :root { color-scheme: light dark; }
        html, body { background: transparent; }
        body { font: 13px/1.45 -apple-system, sans-serif; margin: 0; padding: 2px 4px 12px;
               color: CanvasText; overflow-wrap: anywhere; }
        section { padding: 12px 0; border-top: 1px solid rgba(128,128,128,.3); }
        section:first-child { border-top: 0; padding-top: 4px; }
        section.pending .body, section.pending h1 { opacity: .55; }
        .meta { font-size: 11px; color: GrayText; margin-bottom: 4px; }
        .tag { text-transform: uppercase; letter-spacing: .03em; font-size: 10px; }
        h1 { font-size: 14px; margin: 0 0 8px; }
        a { color: LinkText; }
        table, tbody, tr, td, th, div, p { max-width: 100% !important; }
        table { border-collapse: collapse; }
        td, th { padding: 0 2px; vertical-align: top; }
        blockquote { margin: 6px 0 6px 4px; padding-left: 10px;
                     border-left: 2px solid rgba(128,128,128,.4); color: GrayText; }
        p { margin: 0 0 .6em; }
        </style></head><body>\(body)</body></html>
        """
        guard page != lastHTML else { return }
        lastHTML = page
        if scrollToTop {
            web.loadHTMLString(page, baseURL: nil)
        } else {
            // Keep scroll position when a translation arrives.
            web.evaluateJavaScript("window.scrollY") { [weak self] y, _ in
                guard let self else { return }
                self.pendingScroll = (y as? Double) ?? 0
                self.web.loadHTMLString(page, baseURL: nil)
            }
        }
    }

    private var pendingScroll: Double = 0

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if pendingScroll > 0 {
            webView.evaluateJavaScript("window.scrollTo(0, \(pendingScroll))")
            pendingScroll = 0
        }
    }

    /// Links open in the default browser instead of inside the drawer.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if action.navigationType == .linkActivated, let url = action.request.url {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        // Only our own HTML string may load; block remote loads (tracking pixels, etc.).
        let scheme = action.request.url?.scheme ?? ""
        decisionHandler(scheme == "about" || scheme.isEmpty ? .allow : .cancel)
    }

    @objc private func toggleTapped() {
        showingOriginal.toggle()
        toggleButton.title = showingOriginal ? "Show Translation" : "Show Original"
        render(scrollToTop: true)
    }

    @objc private func copyTapped() {
        // JavaScript is disabled for email content, so read the text back via a temporary page config.
        let text = items.map { item -> String in
            let html = (showingOriginal ? nil : item.translatedHTML) ?? item.originalHTML
            let subject = (showingOriginal ? nil : item.translatedSubject) ?? HTMLPrep.escape(item.originalSubject)
            let full = "<h1>\(subject)</h1>" + html
            let attr = NSAttributedString(html: Data(full.utf8), options: [.characterEncoding: String.Encoding.utf8.rawValue],
                                          documentAttributes: nil)
            return attr?.string ?? ""
        }.joined(separator: "\n\n———\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func closeTapped() { onClose?() }

    @objc private func swapTapped() { onSwapSide?() }

    /// Arrow points to the side the drawer will move to.
    func updateSwapButton() {
        let toLeft = Settings.side != "left"
        swapButton.image = NSImage(systemSymbolName: toLeft ? "arrow.left.to.line" : "arrow.right.to.line",
                                   accessibilityDescription: toLeft ? "Move to left side" : "Move to right side")
        swapButton.toolTip = toLeft ? "Move drawer to the left of Mail" : "Move drawer to the right of Mail"
    }

    // MARK: Showing / docking

    func show(nextTo mail: NSRect) {
        place(nextTo: mail)
        guard !isShown else { return }
        isShown = true
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
    }

    func hide() {
        guard isShown else { return }
        isShown = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.12; panel.animator().alphaValue = 0 }) {
            [weak self] in
            guard let self, !self.isShown else { return }
            self.panel.orderOut(nil)
        }
    }

    /// Dock outside Mail on the chosen side; if there's no room there (e.g. full screen), overlay that edge.
    func place(nextTo mail: NSRect) {
        let w = Drawer.width
        let area = MailWindow.screen(for: mail)?.visibleFrame ?? mail
        let x: CGFloat
        if Settings.side == "left" {
            x = mail.minX - w >= area.minX - 1 ? mail.minX - w : mail.minX
        } else {
            x = mail.maxX + w <= area.maxX + 1 ? mail.maxX : mail.maxX - w
        }
        let frame = NSRect(x: x, y: mail.minY, width: w, height: mail.height).integral
        if panel.frame != frame { panel.setFrame(frame, display: true) }
    }
}
