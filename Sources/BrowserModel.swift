import SwiftUI
import WebKit

struct Favourite: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let symbol: String
    let url: String
}

final class Tab: Identifiable {
    let id = UUID()
    let webView: WKWebView
    var observers: [NSKeyValueObservation] = []

    init(webView: WKWebView) {
        self.webView = webView
    }

    var title: String {
        if let t = webView.title, !t.isEmpty { return t }
        return webView.url?.host ?? "New tab"
    }
}

final class BrowserModel: NSObject, ObservableObject {
    // Set per build via DUO_HOME_HOST in Config.xcconfig / Local.xcconfig.
    static let home: String = {
        let host = Bundle.main.object(forInfoDictionaryKey: "DuoHomeHost") as? String ?? ""
        return "https://" + (host.isEmpty ? "www.google.com" : host)
    }()

    let favourites: [Favourite] = [
        Favourite(title: "Home", symbol: "house", url: BrowserModel.home),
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
    // Bumped whenever tab titles/urls change so the panel redraws.
    @Published var revision = 0

    private var toastWork: DispatchWorkItem?

    override init() {
        super.init()
        let saved = UserDefaults.standard.stringArray(forKey: "tabs") ?? []
        let urls = saved.compactMap(URL.init(string:))
        if urls.isEmpty {
            addTab(URL(string: BrowserModel.home)!)
        } else {
            urls.forEach { addTab($0, select: false) }
            current = min(UserDefaults.standard.integer(forKey: "current"), tabs.count - 1)
        }
    }

    var currentTab: Tab? { tabs.indices.contains(current) ? tabs[current] : nil }

    // MARK: Tabs

    private func makeWebView(configuration: WKWebViewConfiguration? = nil) -> WKWebView {
        let config = configuration ?? {
            let c = WKWebViewConfiguration()
            c.allowsInlineMediaPlayback = true
            c.mediaTypesRequiringUserActionForPlayback = []
            return c
        }()
        config.defaultWebpagePreferences.preferredContentMode = desktopMode ? .desktop : .mobile
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = self
        wv.uiDelegate = self
        wv.allowsBackForwardNavigationGestures = true
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        wv.isOpaque = false
        wv.backgroundColor = .black
        return wv
    }

    @discardableResult
    private func register(_ wv: WKWebView, select: Bool) -> Tab {
        let tab = Tab(webView: wv)
        tab.observers = [
            wv.observe(\.estimatedProgress) { [weak self] _, _ in self?.refresh() },
            wv.observe(\.isLoading) { [weak self] _, _ in self?.refresh() },
            wv.observe(\.title) { [weak self] _, _ in self?.refresh() },
            wv.observe(\.url) { [weak self] _, _ in self?.refresh() },
        ]
        tabs.append(tab)
        if select { current = tabs.count - 1 }
        return tab
    }

    func addTab(_ url: URL, select: Bool = true) {
        let wv = makeWebView()
        register(wv, select: select)
        wv.load(URLRequest(url: url))
    }

    func newTab() {
        addTab(URL(string: BrowserModel.home)!)
    }

    func closeTab(_ tab: Tab) {
        guard let i = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs.remove(at: i)
        if tabs.isEmpty {
            addTab(URL(string: BrowserModel.home)!)
        } else if current >= tabs.count || i < current {
            current = max(0, current - 1)
        }
        refresh()
    }

    func select(_ tab: Tab) {
        if let i = tabs.firstIndex(where: { $0.id == tab.id }) { current = i }
        refresh()
    }

    func cycleTab(_ delta: Int) {
        guard tabs.count > 1 else {
            flash("Only one tab")
            return
        }
        current = (current + delta + tabs.count) % tabs.count
        refresh()
        flash("\(current + 1)/\(tabs.count)  \(currentTab?.title ?? "")")
    }

    // MARK: Navigation

    func go(_ input: String) {
        guard let url = BrowserModel.resolve(input) else { return }
        currentTab?.webView.load(URLRequest(url: url))
        closePanel()
    }

    func reload() {
        currentTab?.webView.reload()
        flash("Reloading")
    }

    func toggleDesktop() {
        desktopMode.toggle()
        UserDefaults.standard.set(desktopMode, forKey: "desktopMode")
        // Content mode is fixed per web view configuration, so rebuild each tab in place.
        let urls = tabs.map { $0.webView.url }
        let keep = current
        tabs.removeAll()
        for u in urls { addTab(u ?? URL(string: BrowserModel.home)!, select: false) }
        current = keep
        refresh()
        flash(desktopMode ? "Desktop sites" : "Mobile sites")
    }

    static func resolve(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains("://"), let u = URL(string: text) { return u }
        let looksLikeHost = !text.contains(" ") && (text.contains(".") || text.hasPrefix("localhost"))
        if looksLikeHost {
            let scheme = text.hasPrefix("localhost") || text.first!.isNumber ? "http" : "https"
            if let u = URL(string: "\(scheme)://\(text)") { return u }
        }
        var comps = URLComponents(string: "https://www.google.com/search")!
        comps.queryItems = [URLQueryItem(name: "q", value: text)]
        return comps.url
    }

    // MARK: Panel + state

    func openPanel() { panelOpen = true }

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

    private func refresh() {
        DispatchQueue.main.async {
            let wv = self.currentTab?.webView
            self.isLoading = wv?.isLoading ?? false
            self.progress = wv?.estimatedProgress ?? 0
            self.revision &+= 1
        }
    }

    func save() {
        UserDefaults.standard.set(tabs.compactMap { $0.webView.url?.absoluteString }, forKey: "tabs")
        UserDefaults.standard.set(current, forKey: "current")
    }
}

extension BrowserModel: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        save()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let code = (error as NSError).code
        if code != NSURLErrorCancelled { flash(error.localizedDescription) }
    }

    // target=_blank and window.open land in a new tab.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        let wv = makeWebView(configuration: configuration)
        register(wv, select: true)
        flash("Opened in new tab")
        return wv
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let tab = tabs.first(where: { $0.webView === webView }) { closeTab(tab) }
    }
}
