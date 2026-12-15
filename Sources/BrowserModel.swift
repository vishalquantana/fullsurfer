import SwiftUI
import WebKit

struct Favourite: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let symbol: String
    let url: String
}

enum SiteMode: String {
    case auto, mobile, desktop
}

/// A short built-in list of the largest ad and tracking networks.
enum AdDomains {
    static let all = [
        "doubleclick.net", "googlesyndication.com", "googleadservices.com", "google-analytics.com",
        "googletagservices.com", "adservice.google.com", "amazon-adsystem.com", "adnxs.com",
        "adsrvr.org", "taboola.com", "outbrain.com", "criteo.com", "criteo.net",
        "rubiconproject.com", "pubmatic.com", "openx.net", "casalemedia.com", "moatads.com",
        "scorecardresearch.com", "quantserve.com", "adform.net", "smartadserver.com",
        "media.net", "bidswitch.net", "3lift.com", "sharethrough.com", "teads.tv",
        "zedo.com", "advertising.com", "adroll.com", "mathtag.com", "serving-sys.com",
    ]
}

@MainActor
final class Tab: Identifiable {
    let id = UUID()
    let webView: WKWebView
    var observers: [NSKeyValueObservation] = []

    var deferredURL: URL?
    var pendingURL: URL?
    var needsReload = false
    // Last rendered frame, shown in the tab overview.
    var snapshot: UIImage?

    var url: URL? { deferredURL ?? pendingURL ?? webView.url }

    init(webView: WKWebView) {
        self.webView = webView
    }

    var title: String {
        if let t = webView.title, !t.isEmpty { return t }
        return url?.host ?? "New tab"
    }
}

@MainActor
final class BrowserModel: NSObject, ObservableObject {
    // Set per build via HOME_HOST in Config.xcconfig / Local.xcconfig.
    static let home: URL = {
        let host = Bundle.main.object(forInfoDictionaryKey: "HomeHost") as? String ?? ""
        if !host.isEmpty, !host.contains("$("),
           let url = URL(string: "https://" + host), url.host?.isEmpty == false {
            return url
        }
        return URL(string: "https://www.google.com")!
    }()

    let favourites: [Favourite] = [
        Favourite(title: "Home", symbol: "house", url: BrowserModel.home.absoluteString),
        Favourite(title: "Search", symbol: "magnifyingglass", url: "https://www.google.com"),
        Favourite(title: "Wikipedia", symbol: "book", url: "https://en.wikipedia.org"),
        Favourite(title: "GitHub", symbol: "chevron.left.forwardslash.chevron.right", url: "https://github.com"),
    ]

    @Published var tabs: [Tab] = []
    @Published var current = 0
    @Published var panelOpen = false
    @Published var overviewOpen = false
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var toast: String?
    @Published var siteMode = SiteMode(rawValue: UserDefaults.standard.string(forKey: "siteMode") ?? "") ?? .auto
    @Published var blockAds = UserDefaults.standard.object(forKey: "blockAds") as? Bool ?? true
    @Published var tapKeys = UserDefaults.standard.bool(forKey: "tapKeys")

    private var toastWork: DispatchWorkItem?
    private var adRules: WKContentRuleList?

    override init() {
        super.init()
        compileAdRules()
        let saved = UserDefaults.standard.stringArray(forKey: "tabs") ?? []
        let selected = UserDefaults.standard.integer(forKey: "current")
        // Keep one slot per saved tab, including blank popups and invalid URLs.
        for value in saved {
            let tab = register(makeWebView())
            tab.deferredURL = Self.pageURL(value) ?? Self.home
        }
        if tabs.isEmpty {
            newTab()
        } else {
            activate(min(max(0, selected), tabs.count - 1))
        }
    }

    private static func pageURL(_ value: String) -> URL? {
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              url.host?.isEmpty == false else { return nil }
        return url
    }

    var currentTab: Tab? { tabs.indices.contains(current) ? tabs[current] : nil }

    // MARK: Tabs

    private func makeWebView(configuration: WKWebViewConfiguration? = nil) -> WKWebView {
        let config = configuration ?? {
            let c = WKWebViewConfiguration()
            c.allowsInlineMediaPlayback = true
            c.mediaTypesRequiringUserActionForPlayback = []
            c.defaultWebpagePreferences.preferredContentMode = contentMode(for: nil)
            if blockAds, let adRules { c.userContentController.add(adRules) }
            installScripts(on: c.userContentController)
            return c
        }()
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.isFindInteractionEnabled = true
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        // Reserve two-finger translation for commands. Keep WebKit's pinch enabled.
        wv.scrollView.panGestureRecognizer.maximumNumberOfTouches = 1
        wv.isOpaque = false
        wv.backgroundColor = .black
        return wv
    }

    private func register(_ wv: WKWebView) -> Tab {
        let tab = Tab(webView: wv)
        tab.observers = [
            wv.observe(\.estimatedProgress) { [weak self] _, _ in self?.refresh() },
            wv.observe(\.isLoading) { [weak self] _, _ in self?.refresh() },
            wv.observe(\.canGoBack) { [weak self] _, _ in self?.refresh() },
            wv.observe(\.canGoForward) { [weak self] _, _ in self?.refresh() },
            wv.observe(\.title) { [weak self] _, _ in self?.refresh() },
            wv.observe(\.url) { [weak self] _, _ in self?.refresh() },
        ]
        tabs.append(tab)
        return tab
    }

    private func activate(_ index: Int) {
        if current != index {
            currentTab?.webView.endEditing(true)
            snapshot(currentTab)
        }
        current = index
        let tab = tabs[index]
        // Restore background pages only when visited.
        if let url = tab.deferredURL {
            tab.deferredURL = nil
            tab.pendingURL = url
            tab.webView.load(URLRequest(url: url))
        } else if tab.needsReload {
            tab.webView.reload()
        }
        tab.needsReload = false
        refresh()
        save()
    }

    func newTab() {
        let tab = register(makeWebView())
        tab.deferredURL = Self.home
        activate(tabs.count - 1)
    }

    func closeTab(_ tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.observers.forEach { $0.invalidate() }
        tab.observers.removeAll()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tab.webView.endEditing(true)
        tab.webView.stopLoading()
        tabs.remove(at: i)
        if tabs.isEmpty {
            newTab()
        } else if i == current {
            activate(min(i, tabs.count - 1))
        } else {
            if i < current { current -= 1 }
            save()
        }
    }

    func select(_ tab: Tab) {
        if let i = tabs.firstIndex(where: { $0.id == tab.id }), i != current { activate(i) }
    }

    func cycleTab(_ delta: Int) {
        guard tabs.count > 1 else {
            flash("Only one tab")
            return
        }
        activate((current + delta + tabs.count) % tabs.count)
        flash("\(current + 1)/\(tabs.count)  \(currentTab?.title ?? "")")
    }

    // MARK: Navigation

    func go(_ input: String) {
        guard let url = BrowserModel.resolve(input) else { return }
        currentTab?.pendingURL = url
        currentTab?.webView.load(URLRequest(url: url))
        save()
        closePanel()
    }

    func reload() {
        guard let tab = currentTab else { return }
        if tab.webView.reload() == nil, let url = tab.pendingURL {
            tab.webView.load(URLRequest(url: url))
        }
        flash("Reloading")
    }

    func cycleSiteMode() {
        switch siteMode {
        case .auto: siteMode = .desktop
        case .desktop: siteMode = .mobile
        case .mobile: siteMode = .auto
        }
        UserDefaults.standard.set(siteMode.rawValue, forKey: "siteMode")
        // Apply preferences on navigation without replacing history or popup windows.
        for tab in tabs { tab.needsReload = true }
        activate(current)
        switch siteMode {
        case .auto: flash("Auto: desktop sites on the big screen")
        case .desktop: flash("Desktop sites")
        case .mobile: flash("Mobile sites")
        }
    }

    // Auto asks for the desktop site whenever the page is wide enough to carry it.
    private func contentMode(for webView: WKWebView?) -> WKWebpagePreferences.ContentMode {
        switch siteMode {
        case .desktop: return .desktop
        case .mobile: return .mobile
        case .auto:
            var width = webView?.bounds.width ?? 0
            if width == 0 { width = currentTab?.webView.bounds.width ?? 0 }
            if width == 0 { width = UIScreen.main.bounds.width }
            return width >= 600 ? .desktop : .mobile
        }
    }

    func find() {
        closePanel()
        DispatchQueue.main.async { [weak self] in
            guard let wv = self?.currentTab?.webView else { return }
            wv.becomeFirstResponder()
            wv.findInteraction?.presentFindNavigator(showingReplace: false)
        }
    }

    // MARK: Tap-to-arrow-key (for presenting slides and demos)

    func toggleTapKeys() {
        tapKeys.toggle()
        UserDefaults.standard.set(tapKeys, forKey: "tapKeys")
        for tab in tabs {
            installScripts(on: tab.webView.configuration.userContentController)
            tab.webView.evaluateJavaScript("window.__tapKeys = \(tapKeys)")
        }
        flash(tapKeys ? "Side taps send ← / →" : "Side taps off")
    }

    private func installScripts(on controller: WKUserContentController) {
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: "window.__tapKeys = \(tapKeys);",
                                              injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.addUserScript(WKUserScript(source: Self.tapKeysScript,
                                              injectionTime: .atDocumentStart, forMainFrameOnly: false))
    }

    // A tap in the outer fifth of the page that lands on nothing interactive becomes an
    // arrow key press. Runs after the page's own click handlers, and backs off if they
    // claimed the tap.
    private static let tapKeysScript = """
    (function () {
      if (window.__tapKeysInstalled) return;
      window.__tapKeysInstalled = true;
      var interactive = 'a[href],button,input,textarea,select,label,summary,video,audio,iframe,' +
        '[role=button],[role=link],[role=tab],[role=menuitem],[onclick],' +
        '[contenteditable=""],[contenteditable=true]';
      function send(key, code) {
        var target = document.activeElement || document.body || document.documentElement;
        ['keydown', 'keyup'].forEach(function (type) {
          var ev = new KeyboardEvent(type, { key: key, code: key, keyCode: code, which: code,
                                             bubbles: true, cancelable: true, composed: true });
          if (ev.keyCode !== code) {
            try {
              Object.defineProperty(ev, 'keyCode', { get: function () { return code; } });
              Object.defineProperty(ev, 'which', { get: function () { return code; } });
            } catch (e) {}
          }
          target.dispatchEvent(ev);
        });
      }
      window.addEventListener('click', function (e) {
        if (!window.__tapKeys || e.defaultPrevented || !e.isTrusted) return;
        var el = e.target;
        if (!(el instanceof Element) || el.closest(interactive)) return;
        if (getComputedStyle(el).cursor === 'pointer') return;
        if (window.getSelection && String(window.getSelection())) return;
        var w = window.innerWidth, x = e.clientX;
        if (x < w * 0.2) send('ArrowLeft', 37);
        else if (x > w * 0.8) send('ArrowRight', 39);
      }, false);
    })();
    """

    // MARK: Ad blocking

    func toggleAds() {
        blockAds.toggle()
        UserDefaults.standard.set(blockAds, forKey: "blockAds")
        applyAdRules()
        currentTab?.webView.reload()
        flash(blockAds ? "Blocking ads and trackers" : "Ad blocking off")
    }

    private func applyAdRules() {
        guard let adRules else { return }
        for tab in tabs {
            let controller = tab.webView.configuration.userContentController
            controller.remove(adRules)
            if blockAds { controller.add(adRules) }
        }
    }

    private func compileAdRules() {
        // Third-party requests only, so visiting one of these sites directly still works.
        let rules = AdDomains.all.map { domain -> [String: Any] in
            let pattern = "^https?://([^/]+\\.)?" + domain.replacingOccurrences(of: ".", with: "\\.") + "[/:]"
            return ["trigger": ["url-filter": pattern, "load-type": ["third-party"]],
                    "action": ["type": "block"]]
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else { return }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "ads-v1", encodedContentRuleList: json
        ) { [weak self] list, _ in
            MainActor.assumeIsolated {
                self?.adRules = list
                self?.applyAdRules()
            }
        }
    }

    static func resolve(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let u = pageURL(text) { return u }
        let looksLikeHost = !text.contains("://") && !text.contains(where: { $0.isWhitespace })
            && (text.contains(".") || text.hasPrefix("localhost"))
        if looksLikeHost {
            let scheme = text.hasPrefix("localhost") || text.first!.isNumber ? "http" : "https"
            if let u = pageURL("\(scheme)://\(text)") { return u }
        }
        var comps = URLComponents(string: "https://www.google.com/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: text)]
        return comps.url
    }

    // MARK: Panel + state

    func openPanel() {
        currentTab?.webView.endEditing(true)
        panelOpen = true
    }

    func closePanel() {
        panelOpen = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func togglePanel() { panelOpen ? closePanel() : openPanel() }

    func openOverview() {
        guard !overviewOpen else { return }
        closePanel()
        currentTab?.webView.endEditing(true)
        // Grab the live page first so the centre card matches what was on screen.
        snapshot(currentTab) { [weak self] in self?.overviewOpen = true }
    }

    func closeOverview() { overviewOpen = false }

    private func snapshot(_ tab: Tab?, then done: (() -> Void)? = nil) {
        guard let tab, tab.webView.window != nil, tab.webView.bounds.width > 0 else {
            done?()
            return
        }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = NSNumber(value: Double(min(tab.webView.bounds.width, 500)))
        tab.webView.takeSnapshot(with: config) { [weak self] image, _ in
            MainActor.assumeIsolated {
                if let image { tab.snapshot = image }
                self?.objectWillChange.send()
                done?()
            }
        }
    }

    func flash(_ text: String) {
        toastWork?.cancel()
        toast = text
        let work = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private nonisolated func refresh() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let wv = self.currentTab?.webView
            let loading = wv?.isLoading ?? false
            let progress = wv?.estimatedProgress ?? 0
            if self.isLoading != loading { self.isLoading = loading }
            if self.progress != progress { self.progress = progress }
            // Titles and history flags belong to WebKit, not @Published properties.
            if self.panelOpen || self.overviewOpen { self.objectWillChange.send() }
        }
    }

    func save() {
        let urls = tabs.map { tab -> String in
            guard let url = tab.url, let scheme = url.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else { return "" }
            return url.absoluteString
        }
        UserDefaults.standard.set(urls, forKey: "tabs")
        UserDefaults.standard.set(current, forKey: "current")
    }
}

extension BrowserModel: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if navigationAction.targetFrame?.isMainFrame != false {
            preferences.preferredContentMode = contentMode(for: webView)
        }
        decisionHandler(.allow, preferences)
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        tabs.first { $0.webView === webView }?.pendingURL = nil
        save()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        save()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        guard code != NSURLErrorCancelled else { return }
        if webView.backForwardList.currentItem != nil {
            tabs.first { $0.webView === webView }?.pendingURL = nil
        }
        save()
        if webView === currentTab?.webView { flash(error.localizedDescription) }
    }

    // target=_blank and window.open land in a new tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let wv = makeWebView(configuration: configuration)
        // WebKit owns the initial navigation, including POST bodies and about:blank.
        let tab = register(wv)
        tab.pendingURL = navigationAction.request.url
        activate(tabs.count - 1)
        flash("Opened in new tab")
        return wv
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tabs.first(where: { $0.webView === webView }) { closeTab(tab) }
    }
}
