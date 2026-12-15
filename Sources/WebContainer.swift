import SwiftUI
import WebKit

/// Hosts the current tab's web view and owns the two-finger gestures.
/// Single-finger touches are left entirely to the page, and the screen edges to iOS.
struct WebContainer: UIViewControllerRepresentable {
    @ObservedObject var model: BrowserModel

    func makeUIViewController(context: Context) -> WebContainerController {
        WebContainerController(model: model)
    }

    func updateUIViewController(_ vc: WebContainerController, context: Context) {
        vc.show(model.currentTab?.webView)
    }
}

final class WebContainerController: UIViewController, UIGestureRecognizerDelegate {
    private let model: BrowserModel
    private weak var shown: WKWebView?

    init(model: BrowserModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let tap = UITapGestureRecognizer(target: self, action: #selector(twoFingerTap))
        tap.numberOfTouchesRequired = 2
        tap.delegate = self
        view.addGestureRecognizer(tap)

        for direction in [UISwipeGestureRecognizer.Direction.left, .right, .up, .down] {
            let swipe = UISwipeGestureRecognizer(target: self, action: #selector(twoFingerSwipe(_:)))
            swipe.numberOfTouchesRequired = 2
            swipe.direction = direction
            swipe.delegate = self
            view.addGestureRecognizer(swipe)
        }
    }

    func show(_ webView: WKWebView?) {
        guard shown !== webView else { return }
        shown?.removeFromSuperview()
        shown = webView
        guard let webView else { return }
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }

    @objc private func twoFingerTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        model.togglePanel()
    }

    @objc private func twoFingerSwipe(_ g: UISwipeGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        switch g.direction {
        case .left: model.cycleTab(1)
        case .right: model.cycleTab(-1)
        case .up: model.openPanel()
        case .down: model.reload()
        default: break
        }
    }

    // Run alongside the web view's own scroll/zoom recognizers instead of fighting them.
    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}
