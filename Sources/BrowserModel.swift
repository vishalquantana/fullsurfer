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

@MainActor
final class Tab: Identifiable {
    let id: UUID
    let webView: WKWebView
    let isPrivate: Bool
    var observers: [NSKeyValueObservation] = []

    var deferredURL: URL?
    var pendingURL: URL?
    var needsReload = false
    // Set while the tab is showing the built-in error page for this address.
    var failedURL: URL?
    // Last rendered frame, shown in the tab overview.
    var snapshot: UIImage?

    var url: URL? { deferredURL ?? pendingURL ?? webView.url }

    init(webView: WKWebView, id: UUID = UUID(), isPrivate: Bool = false) {
        self.webView = webView
        self.id = id
        self.isPrivate = isPrivate
    }

    var title: String {
        if let t = webView.title, !t.isEmpty { return t }
        return url?.host ?? "New tab"
    }
}

struct ReaderArticle: Equatable {
    let title: String
    let byline: String?
    let html: String
    let url: URL
}

@MainActor
final class BrowserModel: NSObject, ObservableObject {
    // Set per build via HOME_HOST in Config.xcconfig / Local.xcconfig.
    private static let defaultHome: URL = {
        let host = Bundle.main.object(forInfoDictionaryKey: "HomeHost") as? String ?? ""
        if !host.isEmpty, !host.contains("$("),
           let url = URL(string: "https://" + host), url.host?.isEmpty == false {
            return url
        }
        return URL(string: "https://www.google.com")!
    }()

    /// The build's default, unless the user picked their own home page.
    static var home: URL {
        UserDefaults.standard.string(forKey: "homeURL").flatMap(pageURL) ?? defaultHome
    }

    func setHomeToCurrentPage() {
        guard let url = currentTab?.url, Self.pageURL(url.absoluteString) != nil else {
            return flash("This page can't be Home")
        }
        UserDefaults.standard.set(url.absoluteString, forKey: "homeURL")
        objectWillChange.send()
        flash("Home set to \(url.host ?? url.absoluteString)")
    }

    func resetHome() {
        UserDefaults.standard.removeObject(forKey: "homeURL")
        objectWillChange.send()
        flash("Home reset to \(Self.defaultHome.host ?? "default")")
    }

    var favourites: [Favourite] { [
        Favourite(title: "Home", symbol: "house", url: BrowserModel.home.absoluteString),
        Favourite(title: "Search", symbol: "magnifyingglass", url: "https://www.google.com"),
        Favourite(title: "Quantana", symbol: "building.2", url: "https://quantana.com.au"),
    ] }

    @Published var tabs: [Tab] = []
    @Published var current = 0
    @Published var panelOpen = false
    @Published var reader: ReaderArticle?
    @Published var overviewOpen = false
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var toast: String?
    @Published var siteMode = SiteMode(rawValue: UserDefaults.standard.string(forKey: "siteMode") ?? "") ?? .auto
    @Published var blockAds = UserDefaults.standard.object(forKey: "blockAds") as? Bool ?? true
    @Published var unblockedHosts = UserDefaults.standard.stringArray(forKey: "unblockedHosts") ?? []
    @Published var tapKeys = UserDefaults.standard.bool(forKey: "tapKeys")
    @Published var openCopiedLinks = UserDefaults.standard.object(forKey: "openCopiedLinks") as? Bool ?? true

    @Published var bubble: CGPoint?
    /// Set by the bubble's Zoom button; WebContainer performs the zoom at this point and clears it.
    @Published var zoomRequest: CGPoint?
    private var bubbleWork: DispatchWorkItem?
    private var bubbleShownAt: CFTimeInterval = 0

    private var toastWork: DispatchWorkItem?
    private var blockLists: [WKContentRuleList] = []
    private var downloads: [ObjectIdentifier: URL] = [:]

    override init() {
        super.init()
        compileAdRules()
        let saved = UserDefaults.standard.stringArray(forKey: "tabs") ?? []
        let selected = UserDefaults.standard.integer(forKey: "current")
        // Keep one slot per saved tab, including blank popups and invalid URLs.
        let ids = UserDefaults.standard.stringArray(forKey: "tabIDs") ?? []
        for (i, value) in saved.enumerated() {
            let id = ids.indices.contains(i) ? UUID(uuidString: ids[i]) : nil
            let tab = register(makeWebView(), id: id ?? UUID())
            tab.deferredURL = Self.pageURL(value) ?? Self.home
            // Previews survive relaunches, so the tab view is never a wall of blanks.
            tab.snapshot = UIImage(contentsOfFile: Self.snapshotFile(tab.id).path)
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

    // Shared by every private tab; dropped when the last one closes, so the next starts clean.
    private var privateStore: WKWebsiteDataStore?

    private func makeWebView(configuration: WKWebViewConfiguration? = nil, isPrivate: Bool = false) -> WKWebView {
        let config = configuration ?? {
            let c = WKWebViewConfiguration()
            c.allowsInlineMediaPlayback = true
            c.mediaTypesRequiringUserActionForPlayback = []
            c.defaultWebpagePreferences.preferredContentMode = contentMode(for: nil)
            addRules(to: c.userContentController, host: nil, isPrivate: isPrivate)
            installScripts(on: c.userContentController, isPrivate: isPrivate)
            if isPrivate {
                if privateStore == nil { privateStore = .nonPersistent() }
                c.websiteDataStore = privateStore!
            }
            return c
        }()
        // Let every page zoom, including ones that ask the browser to lock the scale.
        config.ignoresViewportScaleLimits = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.isFindInteractionEnabled = true
        wv.navigationDelegate = self
        wv.uiDelegate = self
        // Edge swipes are handled by WebContainer, which also reports a dead end.
        wv.allowsBackForwardNavigationGestures = false
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        // Reserve two-finger translation for commands. Keep WebKit's pinch enabled.
        wv.scrollView.panGestureRecognizer.maximumNumberOfTouches = 1
        wv.isOpaque = false
        wv.backgroundColor = .black
        return wv
    }

    private func register(_ wv: WKWebView, id: UUID = UUID(), isPrivate: Bool = false) -> Tab {
        let tab = Tab(webView: wv, id: id, isPrivate: isPrivate)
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
        hideBubble()
        let previousIndex = current
        if current != index {
            currentTab?.webView.endEditing(true)
            snapshot(currentTab)
        }
        current = index
        reader = nil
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
        if tab.isPrivate, index != previousIndex { flash("Private tab") }
        refresh()
        save()
    }

    func newTab() {
        let tab = register(makeWebView())
        tab.deferredURL = Self.home
        activate(tabs.count - 1)
    }

    func newPrivateTab() {
        let tab = register(makeWebView(isPrivate: true), isPrivate: true)
        tab.deferredURL = Self.home
        activate(tabs.count - 1)
        flash("Private tab")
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
        if tab.isPrivate, !tabs.contains(where: \.isPrivate) { endPrivateSession() }
        try? FileManager.default.removeItem(at: Self.snapshotFile(tab.id))
        if tabs.isEmpty {
            newTab()
        } else if i == current {
            activate(min(i, tabs.count - 1))
        } else {
            if i < current { current -= 1 }
            save()
        }
    }

    /// The last private tab closed: wipe its data and forget anything changed in private.
    private func endPrivateSession() {
        privateStore?.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {}
        privateStore = nil
        privateTextSizes.removeAll()
        privateUnblocked.removeAll()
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

    func goBack() {
        guard let wv = currentTab?.webView, wv.canGoBack else { return flash("No page to go back to") }
        hideBubble()
        wv.goBack()
    }

    func goForward() {
        guard let wv = currentTab?.webView, wv.canGoForward else { return flash("No page to go forward to") }
        hideBubble()
        wv.goForward()
    }

    func reload() {
        guard let tab = currentTab else { return }
        hideBubble()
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

    // MARK: Reader

    private static let readabilitySource: String? = Bundle.main
        .url(forResource: "Readability", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    func toggleReader() {
        if reader != nil { return closeReader() }
        guard let tab = currentTab, let url = tab.url, let source = Self.readabilitySource else { return }
        let script = source + """
        ;(function () {
          var a = new Readability(document.cloneNode(true)).parse();
          if (!a || !a.textContent || a.textContent.length < 500) return null;
          return { title: a.title || document.title, byline: a.byline || a.siteName || '', html: a.content };
        })();
        """
        tab.webView.evaluateJavaScript(script) { [weak self] result, _ in
            MainActor.assumeIsolated {
                guard let self, self.currentTab === tab, tab.url == url else { return }
                guard let dict = result as? [String: Any], let html = dict["html"] as? String else {
                    return self.flash("No article on this page")
                }
                let byline = (dict["byline"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                self.reader = ReaderArticle(title: dict["title"] as? String ?? "", byline: byline, html: html, url: url)
            }
        }
    }

    func closeReader() { reader = nil }

    /// A link tapped in reader view opens in the tab behind it.
    func openFromReader(_ url: URL) {
        reader = nil
        go(url.absoluteString)
    }

    // MARK: Text size (remembered per site)

    private static let textSizes: [Double] = [0.5, 0.67, 0.75, 0.85, 1, 1.15, 1.25, 1.5, 1.75, 2]

    /// Sizes and site exceptions changed in private tabs. Kept in memory on top of the saved
    /// values, never written to disk, and dropped when the last private tab closes.
    private var privateTextSizes: [String: Double] = [:]
    @Published private var privateUnblocked: [String: Bool] = [:]

    func textSize(for host: String?, isPrivate: Bool = false) -> Double {
        guard let host else { return 1 }
        if isPrivate, let size = privateTextSizes[host] { return size }
        return (UserDefaults.standard.dictionary(forKey: "textSizes") as? [String: Double])?[host] ?? 1
    }

    var currentTextSize: Double { textSize(for: currentTab?.url?.host, isPrivate: currentTab?.isPrivate == true) }

    // Scales text only and lets the page reflow. (WKWebView.pageZoom shrinks the whole
    // page instead and leaves an empty band beside it.)
    private func applyTextSize(to webView: WKWebView) {
        let isPrivate = tabs.first { $0.webView === webView }?.isPrivate ?? false
        let size = textSize(for: webView.url?.host, isPrivate: isPrivate)
        let value = size == 1 ? "" : "\(Int((size * 100).rounded()))%"
        webView.evaluateJavaScript("document.documentElement.style.webkitTextSizeAdjust = '\(value)'")
    }

    /// Steps the page's text size down (-1), up (+1) or back to 100% (0).
    func stepTextSize(_ delta: Int) {
        guard let tab = currentTab, let host = tab.url?.host else { return }
        let sizes = Self.textSizes
        let nearest = sizes.indices.min { abs(sizes[$0] - currentTextSize) < abs(sizes[$1] - currentTextSize) } ?? 4
        let size = delta == 0 ? 1 : sizes[max(0, min(sizes.count - 1, nearest + delta))]
        if tab.isPrivate {
            privateTextSizes[host] = size
        } else {
            var saved = UserDefaults.standard.dictionary(forKey: "textSizes") as? [String: Double] ?? [:]
            saved[host] = size == 1 ? nil : size
            UserDefaults.standard.set(saved, forKey: "textSizes")
        }
        for other in tabs where other.url?.host == host { applyTextSize(to: other.webView) }
        objectWillChange.send()
    }

    // MARK: Copied links

    func toggleOpenCopiedLinks() {
        openCopiedLinks.toggle()
        UserDefaults.standard.set(openCopiedLinks, forKey: "openCopiedLinks")
        flash(openCopiedLinks ? "Copied links open in a new tab" : "Copied links left alone")
    }

    /// Called whenever the app comes to the front. A link copied elsewhere since last time
    /// opens in a new tab (or switches to the tab that already shows it).
    func openCopiedLink() {
        let board = UIPasteboard.general
        let change = board.changeCount
        guard openCopiedLinks, change != UserDefaults.standard.integer(forKey: "pasteboardChange") else { return }
        UserDefaults.standard.set(change, forKey: "pasteboardChange")
        // Checking for a URL pattern doesn't read the clipboard, so it never triggers the
        // paste prompt. Only a real link gets read.
        board.detectPatterns(for: [.probableWebURL]) { result in
            guard case .success(let found) = result, found.contains(.probableWebURL) else { return }
            Task { @MainActor [weak self] in
                guard let self, let text = board.url?.absoluteString ?? board.string,
                      let url = Self.pageURL(text.trimmingCharacters(in: .whitespacesAndNewlines))
                        ?? Self.resolve(text).flatMap({ Self.pageURL($0.absoluteString) }),
                      !text.contains(where: \.isWhitespace) || board.url != nil else { return }
                self.openInTab(url)
            }
        }
    }

    /// A page sent from another app's share sheet arrives as fullsurfer://open?url=<page>.
    func openShared(_ link: URL) {
        guard link.scheme == "fullsurfer",
              let page = URLComponents(url: link, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "url" })?.value,
              let url = Self.pageURL(page) else { return }
        openInTab(url, message: "Opened shared page")
    }

    private func openInTab(_ url: URL, message: String = "Opened copied link") {
        closePanel()
        closeOverview()
        if let existing = tabs.first(where: { !$0.isPrivate && $0.url?.absoluteString == url.absoluteString }) {
            select(existing)
            return flash("Already open: \(url.host ?? "")")
        }
        let tab = register(makeWebView())
        tab.deferredURL = url
        activate(tabs.count - 1)
        flash(message)
    }

    // MARK: Tap-to-arrow-key (for presenting slides and demos)

    func toggleTapKeys() {
        tapKeys.toggle()
        UserDefaults.standard.set(tapKeys, forKey: "tapKeys")
        for tab in tabs {
            installScripts(on: tab.webView.configuration.userContentController, isPrivate: tab.isPrivate)
            tab.webView.evaluateJavaScript("window.__tapKeys = \(tapKeys)")
        }
        flash(tapKeys ? "Side taps send ← / →" : "Side taps off")
    }

    private func installScripts(on controller: WKUserContentController, isPrivate: Bool) {
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: "window.__tapKeys = \(tapKeys);",
                                              injectionTime: .atDocumentStart, forMainFrameOnly: false))
        controller.addUserScript(WKUserScript(source: Self.tapKeysScript,
                                              injectionTime: .atDocumentStart, forMainFrameOnly: false))
        // Cookie banners: answer "reject all" for the user, except on sites where blocking is off.
        if blockAds, let consent = Self.autoconsentSource,
           let skip = try? JSONSerialization.data(withJSONObject: unblocked(isPrivate: isPrivate)),
           let skipJSON = String(data: skip, encoding: .utf8) {
            let guarded = """
            (function () {
              var skip = \(skipJSON);
              var h = location.hostname;
              try {
                if (window.top !== window) {
                  var ao = location.ancestorOrigins;
                  if (ao && ao.length) h = new URL(ao[ao.length - 1]).hostname;
                  else if (document.referrer) h = new URL(document.referrer).hostname;
                }
              } catch (e) {}
              h = h.toLowerCase().replace(/^www\\./, '');
              if (skip.some(function (d) { return h === d || h.endsWith('.' + d); })) return;
              \(consent)
            })();
            """
            controller.addUserScript(WKUserScript(source: guarded, injectionTime: .atDocumentStart,
                                                  forMainFrameOnly: false))
        }
    }

    private static let autoconsentSource: String? = Bundle.main
        .url(forResource: "autoconsent.standalone", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    /// Sends a left or right arrow key press to the current page (used by the watch remote).
    func pressArrow(right: Bool) {
        let (key, code) = right ? ("ArrowRight", 39) : ("ArrowLeft", 37)
        currentTab?.webView.evaluateJavaScript("window.__sendKey && window.__sendKey('\(key)', \(code))")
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
      window.__sendKey = send;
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

    /// Sites where blocking is off. Private tabs see the saved list with their own changes on top.
    func unblocked(isPrivate: Bool) -> [String] {
        isPrivate ? SiteExceptions.overlaid(unblockedHosts, with: privateUnblocked) : unblockedHosts
    }

    var currentSiteUnblocked: Bool {
        SiteExceptions.contains(unblocked(isPrivate: currentTab?.isPrivate == true), host: currentTab?.url?.host)
    }

    func toggleBlockingForCurrentSite() {
        guard let tab = currentTab, let raw = tab.url?.host else { return flash("No site open") }
        let host = SiteExceptions.normalise(raw)
        let turningOff = !currentSiteUnblocked
        if tab.isPrivate {
            if turningOff {
                privateUnblocked[host] = true
            } else {
                for h in unblocked(isPrivate: true) where SiteExceptions.contains([h], host: raw) { privateUnblocked[h] = false }
            }
        } else {
            if turningOff { unblockedHosts.append(host) } else { unblockedHosts.removeAll { SiteExceptions.contains([$0], host: raw) } }
            UserDefaults.standard.set(unblockedHosts, forKey: "unblockedHosts")
        }
        applyRules()
        installScriptsEverywhere()
        tab.webView.reload()
        flash(turningOff ? "Blocking off for \(host)" : "Blocking on for \(host)")
    }

    private func installScriptsEverywhere() {
        for tab in tabs { installScripts(on: tab.webView.configuration.userContentController, isPrivate: tab.isPrivate) }
    }

    func toggleAds() {
        blockAds.toggle()
        UserDefaults.standard.set(blockAds, forKey: "blockAds")
        applyRules()
        installScriptsEverywhere()
        currentTab?.webView.reload()
        flash(blockAds ? "Blocking ads and trackers" : "Ad blocking off")
    }

    /// WebKit runs every rule list on its own, so a site exception can't cancel the block
    /// lists from inside another list. Instead a page on an excepted site gets no lists at all.
    func addRules(to controller: WKUserContentController, host: String?, isPrivate: Bool) {
        guard blockAds, !SiteExceptions.contains(unblocked(isPrivate: isPrivate), host: host) else { return }
        blockLists.forEach(controller.add)
    }

    /// Sets one tab's lists for the page it is showing or about to show.
    private func applyRules(to tab: Tab, host: String?) {
        let controller = tab.webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        addRules(to: controller, host: host, isPrivate: tab.isPrivate)
    }

    private func applyRules() {
        for tab in tabs { applyRules(to: tab, host: tab.url?.host) }
    }

    // Bundled EasyList + EasyPrivacy. Compiled once per list version, then looked up instantly.
    private func compileAdRules() {
        let bundle = Bundle.main
        let version = BlocklistConverter.cacheVersion(bundle.url(forResource: "VERSION", withExtension: nil)
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) })
        let files = (bundle.urls(forResourcesWithExtension: "json", subdirectory: nil) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("blocklist-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        let store = WKContentRuleListStore.default()!
        var compiled: [Int: WKContentRuleList] = [:]
        let group = DispatchGroup()
        for (i, file) in files.enumerated() {
            let id = "\(file.deletingPathExtension().lastPathComponent)-\(version)"
            group.enter()
            store.lookUpContentRuleList(forIdentifier: id) { found, _ in
                if let found {
                    DispatchQueue.main.async { compiled[i] = found; group.leave() }
                    return
                }
                let json = (try? String(contentsOf: file, encoding: .utf8)) ?? "[]"
                store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) { list, _ in
                    DispatchQueue.main.async { if let list { compiled[i] = list }; group.leave() }
                }
            }
        }
        group.notify(queue: .main) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.blockLists = compiled.keys.sorted().compactMap { compiled[$0] }
                self.applyRules()
            }
        }
        // Old compiled versions (and the retired "ads-v1" and "exceptions" lists) are just disk space.
        store.getAvailableContentRuleListIdentifiers { ids in
            for old in ids ?? [] where !(old.hasPrefix("blocklist-") && old.hasSuffix("-\(version)")) {
                store.removeContentRuleList(forIdentifier: old) { _ in }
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
        hideBubble()
        currentTab?.webView.endEditing(true)
        panelOpen = true
    }

    func closePanel() {
        panelOpen = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func togglePanel() { panelOpen ? closePanel() : openPanel() }

    func openOverview() {
        hideBubble()
        guard !overviewOpen else { return }
        closePanel()
        currentTab?.webView.endEditing(true)
        // Grab the live page first so the centre card matches what was on screen.
        snapshot(currentTab) { [weak self] in self?.overviewOpen = true }
    }

    func closeOverview() { overviewOpen = false }

    // MARK: Action bubble

    func showBubble(at point: CGPoint) {
        bubble = point
        bubbleShownAt = CACurrentMediaTime()
        scheduleBubbleHide()
    }

    /// A single tap on the page dismisses the bubble. The second tap of the double tap that
    /// just opened it fires the same tap recognizer, in either order, so ignore taps right after.
    func hideBubbleForTap() {
        guard CACurrentMediaTime() - bubbleShownAt > 0.35 else { return }
        hideBubble()
    }

    func hideBubble() {
        bubbleWork?.cancel()
        if bubble != nil { bubble = nil }
    }

    private func scheduleBubbleHide() {
        bubbleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.bubble = nil }
        bubbleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: work)
    }

    var pageIsZoomed: Bool {
        guard let s = currentTab?.webView.scrollView else { return false }
        return s.zoomScale > s.minimumZoomScale * 1.05
    }

    #if DEBUG
    func pinBubble(at point: CGPoint) { bubbleWork?.cancel(); bubble = point; bubbleShownAt = CACurrentMediaTime() }
    #endif

    private nonisolated static func snapshotFile(_ id: UUID) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("snapshots/\(id.uuidString).jpg")
    }

    private func snapshot(_ tab: Tab?, then done: (() -> Void)? = nil) {
        guard let tab, tab.webView.window != nil, tab.webView.bounds.width > 0 else {
            done?()
            return
        }
        let config = WKSnapshotConfiguration()
        config.snapshotWidth = NSNumber(value: Double(min(tab.webView.bounds.width, 500)))
        tab.webView.takeSnapshot(with: config) { [weak self] image, _ in
            MainActor.assumeIsolated {
                if let image {
                    tab.snapshot = image
                    if !tab.isPrivate {
                        let file = Self.snapshotFile(tab.id)
                        DispatchQueue.global(qos: .utility).async {
                            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                                     withIntermediateDirectories: true)
                            try? image.jpegData(compressionQuality: 0.7)?.write(to: file, options: .atomic)
                        }
                    }
                }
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
        let entries = tabs.map { tab -> TabPersistence.Entry in
            var url = ""
            if let u = tab.url, let scheme = u.scheme?.lowercased(), scheme == "https" || scheme == "http" {
                url = u.absoluteString
            }
            return .init(url: url, id: tab.id.uuidString, isPrivate: tab.isPrivate)
        }
        let out = TabPersistence.saved(entries, current: current)
        UserDefaults.standard.set(out.urls, forKey: "tabs")
        UserDefaults.standard.set(out.ids, forKey: "tabIDs")
        UserDefaults.standard.set(out.current, forKey: "current")
    }
}

extension BrowserModel: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if navigationAction.targetFrame?.isMainFrame != false {
            preferences.preferredContentMode = contentMode(for: webView)
        }
        // A new page in this tab: set its block lists for the site it is going to.
        if navigationAction.targetFrame?.isMainFrame == true, let url = navigationAction.request.url,
           ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
           let tab = tabs.first(where: { $0.webView === webView }) {
            applyRules(to: tab, host: url.host)
        }
        // Phone, mail, maps and other apps' links belong to the system.
        if let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data", "file", "javascript"].contains(scheme) {
            UIApplication.shared.open(url)
            decisionHandler(.cancel, preferences)
            return
        }
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow, preferences)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        if webView === currentTab?.webView {
            reader = nil
            hideBubble()
        }
        if let tab = tabs.first(where: { $0.webView === webView }) {
            // The error page is a blank document; keep showing the address that failed.
            let onErrorPage = webView.url?.scheme == "about" && tab.failedURL != nil
            tab.pendingURL = onErrorPage ? tab.failedURL : nil
            if !onErrorPage { tab.failedURL = nil }
        }
        applyTextSize(to: webView)
        save()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        applyTextSize(to: webView)
        // Refresh the preview once the page has had a moment to paint.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, webView === self.currentTab?.webView, !self.overviewOpen else { return }
            self.snapshot(self.currentTab)
        }
        save()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        guard code != NSURLErrorCancelled else { return }
        if webView.backForwardList.currentItem != nil {
            tabs.first { $0.webView === webView }?.pendingURL = nil
        }
        save()
        showError(error, in: webView)
    }

    private func showError(_ error: Error, in webView: WKWebView) {
        guard let tab = tabs.first(where: { $0.webView === webView }) else { return }
        let failed = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? tab.url
        func escaped(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        let address = escaped(failed?.absoluteString ?? "")
        let retry = address.isEmpty ? "" : "<a href=\"\(address)\">Try again</a>"
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          body { margin: 0; min-height: 100vh; display: flex; align-items: center; justify-content: center;
                 background: #0f1726; color: #ede8dd; font: 17px -apple-system, sans-serif; }
          main { max-width: 30em; padding: 32px; }
          h1 { font: 600 24px ui-serif, Georgia, serif; margin: 0 0 12px; }
          p { color: #9aa3b5; line-height: 1.5; margin: 0 0 10px; word-break: break-word; }
          a { display: inline-block; margin-top: 14px; padding: 12px 22px; border-radius: 10px;
              background: #ede8dd; color: #0f1726; text-decoration: none; font-weight: 600; }
        </style>
        <main>
          <h1>This page didn't load</h1>
          <p>\(escaped(error.localizedDescription))</p>
          <p>\(address)</p>
          \(retry)
        </main>
        """
        tab.failedURL = failed
        webView.loadHTMLString(html, baseURL: nil)
    }

    // MARK: Page dialogs

    /// Presents over whatever is on screen. Returns false if there is nowhere to present.
    @discardableResult
    private func present(_ controller: UIViewController) -> Bool {
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
              var top = scene.keyWindow?.rootViewController else { return false }
        while let next = top.presentedViewController { top = next }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
        return true
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        if !present(alert) { completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: frame.request.url?.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        if !present(alert) { completionHandler(false) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: frame.request.url?.host, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
            completionHandler(alert?.textFields?.first?.text)
        })
        if !present(alert) { completionHandler(nil) }
    }

    // target=_blank and window.open land in a new tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let opener = tabs.first { $0.webView === webView }
        // The copied configuration shares the opener's controller. Block lists are set per tab,
        // so give the new tab its own.
        let controller = WKUserContentController()
        addRules(to: controller, host: navigationAction.request.url?.host, isPrivate: opener?.isPrivate ?? false)
        installScripts(on: controller, isPrivate: opener?.isPrivate ?? false)
        configuration.userContentController = controller
        let wv = makeWebView(configuration: configuration)
        // WebKit owns the initial navigation, including POST bodies and about:blank.
        let tab = register(wv, isPrivate: opener?.isPrivate ?? false)
        tab.pendingURL = navigationAction.request.url
        activate(tabs.count - 1)
        flash("Opened in new tab")
        return wv
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tabs.first(where: { $0.webView === webView }) { closeTab(tab) }
    }
}

// Downloads land in a temporary folder, then the share sheet offers Save to Files and friends.
extension BrowserModel: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("downloads/\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(suggestedFilename)
        downloads[ObjectIdentifier(download)] = file
        flash("Downloading \(suggestedFilename)")
        completionHandler(file)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        present(UIActivityViewController(activityItems: [file], applicationActivities: nil))
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        downloads.removeValue(forKey: ObjectIdentifier(download))
        flash("Download failed")
    }
}
