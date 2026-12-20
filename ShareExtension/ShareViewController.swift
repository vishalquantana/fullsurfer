import UIKit
import UniformTypeIdentifiers

/// "FullSurfer" in the share sheet: takes the shared page and opens it in a new tab.
/// There is no UI; the extension hands the link to the app and closes.
final class ShareViewController: UIViewController {
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task { await handOver() }
    }

    private func handOver() async {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem] ?? [])
            .flatMap { $0.attachments ?? [] }
        var page: URL?
        for provider in providers where page == nil {
            if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                page = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                      let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                page = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        if let page, ["http", "https"].contains(page.scheme?.lowercased() ?? "") {
            var link = URLComponents()
            link.scheme = "fullsurfer"
            link.host = "open"
            link.queryItems = [URLQueryItem(name: "url", value: page.absoluteString)]
            if let url = link.url { open(url) }
        }
        extensionContext?.completeRequest(returningItems: nil)
    }

    // Extensions can't open other apps directly; the application object further up the
    // responder chain can.
    private func open(_ url: URL) {
        var responder: UIResponder? = self
        while let next = responder {
            if let app = next as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = next.next
        }
    }
}
