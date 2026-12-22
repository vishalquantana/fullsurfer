import SwiftUI
import WebKit

/// Just the words and pictures. JavaScript is off; links go back to the tab.
struct ReaderView: UIViewRepresentable {
    @EnvironmentObject var model: BrowserModel
    let article: ReaderArticle

    private static let css: String = Bundle.main.url(forResource: "reader", withExtension: "css")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.websiteDataStore = .nonPersistent()
        // Articles carry tracking pixels too.
        model.addRules(to: config.userContentController, host: article.url.host,
                       isPrivate: model.currentTab?.isPrivate == true)
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = .black
        wv.scrollView.contentInsetAdjustmentBehavior = .never
        // Two fingers are for commands here too, as on the page. Pinch still zooms.
        wv.scrollView.panGestureRecognizer.maximumNumberOfTouches = 1
        let twoTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.twoFingerTap))
        twoTap.numberOfTouchesRequired = 2
        twoTap.delaysTouchesEnded = false
        twoTap.delegate = context.coordinator
        wv.addGestureRecognizer(twoTap)
        context.coordinator.twoTap = twoTap
        let swipe = TwoFingerSwipe(target: context.coordinator, action: #selector(Coordinator.twoFingerSwipe(_:)))
        swipe.delaysTouchesEnded = false
        swipe.delegate = context.coordinator
        wv.addGestureRecognizer(swipe)
        context.coordinator.swipe = swipe
        let edge = UIScreenEdgePanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.edge(_:)))
        edge.edges = .left
        wv.addGestureRecognizer(edge)
        let dbl = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        dbl.numberOfTapsRequired = 2
        wv.addGestureRecognizer(dbl)
        // A tap or a scroll in the reader closes the bubble, and still reaches the page.
        let outside = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap))
        outside.cancelsTouchesInView = false
        outside.delaysTouchesEnded = false
        outside.delegate = context.coordinator
        wv.addGestureRecognizer(outside)
        wv.scrollView.panGestureRecognizer.addTarget(context.coordinator, action: #selector(Coordinator.scrolled))
        load(into: wv)
        context.coordinator.loaded = article
        return wv
    }

    func updateUIView(_ wv: WKWebView, context: Context) {
        if context.coordinator.loaded != article { load(into: wv); context.coordinator.loaded = article }
    }

    private func load(into wv: WKWebView) {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
        }
        let size = Int((model.textSize(for: article.url.host, isPrivate: model.currentTab?.isPrivate == true) * 100).rounded())
        let byline = article.byline.map { "<p class=\"byline\">\(esc($0))</p>" } ?? ""
        let html = """
        <!doctype html><meta name="viewport" content="width=device-width, initial-scale=1">
        <style>:root{--fs-text:\(size)%}\(Self.css)</style>
        <main><h1>\(esc(article.title))</h1>\(byline)\(article.html)</main>
        """
        wv.loadHTMLString(html, baseURL: article.url)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, UIGestureRecognizerDelegate {
        let model: BrowserModel
        var loaded: ReaderArticle?
        weak var twoTap: UITapGestureRecognizer?
        weak var swipe: TwoFingerSwipe?
        init(model: BrowserModel) { self.model = model }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // A #section link scrolls within the article; any other link goes to the tab.
            if action.navigationType == .linkActivated, let url = action.request.url,
               !Self.sameDocument(url, loaded?.url) {
                decisionHandler(.cancel)
                Task { @MainActor in self.model.openFromReader(url) }
                return
            }
            decisionHandler(.allow)
        }

        private static func sameDocument(_ a: URL, _ b: URL?) -> Bool {
            guard let b, a.fragment != nil else { return false }
            func base(_ u: URL) -> String { u.absoluteString.components(separatedBy: "#")[0] }
            return base(a) == base(b)
        }

        @objc func twoFingerTap() {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { @MainActor in self.model.togglePanel() }
        }

        @objc func twoFingerSwipe(_ g: TwoFingerSwipe) {
            let direction = g.direction
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
            Task { @MainActor in
                switch direction {
                case .left: self.model.cycleTab(1)
                case .right: self.model.cycleTab(-1)
                case .up: self.model.openPanel()
                case .down: self.model.reload()
                default: break
                }
            }
        }

        @objc func edge(_ g: UIScreenEdgePanGestureRecognizer) {
            if g.state == .ended, g.translation(in: g.view).x > 50 {
                Task { @MainActor in self.model.closeReader() }
            }
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            let p = g.location(in: g.view?.window)
            Task { @MainActor in self.model.showBubble(at: p) }
        }

        @objc func singleTap() { Task { @MainActor in self.model.hideBubbleForTap() } }
        @objc func scrolled() { Task { @MainActor in self.model.hideBubble() } }

        // The two-finger commands never share their touches with a pinch or WebKit's two-finger tap.
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            guard g === twoTap || g === swipe else { return true }
            if other is UIPinchGestureRecognizer { return false }
            if let tap = other as? UITapGestureRecognizer, tap.numberOfTouchesRequired == 2 { return false }
            return true
        }

        // The panel tap wins over WebKit's own two-finger tap (zoom out).
        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            g === twoTap && other !== twoTap && (other as? UITapGestureRecognizer)?.numberOfTouchesRequired == 2
        }
    }
}
