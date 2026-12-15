import SwiftUI
import WebKit

struct Favourite: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let symbol: String
    let url: String
}

@MainActor
final class Tab: Identifiable {
    let id = UUID()
    let webView: WKWebView
    var observers: [NSKeyValueObservation] = []

    var deferredURL: URL?
    var pendingURL: URL?
    var needsReload = false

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
    // Set per build via DUO_HOME_HOST in Config.xcconfig / Local.xcconfig.
    static let home: URL = {
        let host = Bundle.main.object(forInfoDictionaryKey: "DuoHomeHost") as? String ?? ""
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
    @Published var isLoading = false
    @Published var progress: Double = 0
    @Published var toast: String?
    @Published var desktopMode: Bool = UserDefaults.standard.bool(forKey: "desktopMode")

    private var toastWork: DispatchWorkItem?

    override init() {
        super.init()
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
            c.defaultWebpagePreferences.preferredContentMode = desktopMode ? .desktop : .mobile
            return c
        }()
        let wv = WKWebView(frame: .zero, configuration: config)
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
        if current != index { currentTab?.webView.endEditing(true) }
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

    func toggleDesktop() {
        desktopMode.toggle()
        UserDefaults.standard.set(desktopMode, forKey: "desktopMode")
        // Apply preferences on navigation without replacing history or popup windows.
        for tab in tabs { tab.needsReload = true }
        activate(current)
        flash(desktopMode ? "Desktop sites" : "Mobile sites")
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
            if self.panelOpen { self.objectWillChange.send() }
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
            preferences.preferredContentMode = desktopMode ? .desktop : .mobile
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
