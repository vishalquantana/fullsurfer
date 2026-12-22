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
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.navigationDelegate = context.coordinator
        wv.isOpaque = false
        wv.backgroundColor = .black
        wv.scrollView.contentInsetAdjustmentBehavior = .never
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
        let size = Int((model.textSize(for: article.url.host) * 100).rounded())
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
        init(model: BrowserModel) { self.model = model }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if action.navigationType == .linkActivated, let url = action.request.url {
                decisionHandler(.cancel)
                Task { @MainActor in self.model.openFromReader(url) }
                return
            }
            decisionHandler(.allow)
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

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
