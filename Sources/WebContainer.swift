import SwiftUI
import Combine
import WebKit
import UIKit.UIGestureRecognizerSubclass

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
    private var cancellables = Set<AnyCancellable>()
    /// Web views whose scroll pan already hides the bubble, so the target is added once each.
    private let scrollWatched = NSHashTable<WKWebView>.weakObjects()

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
        tap.delaysTouchesEnded = false
        tap.delegate = self
        view.addGestureRecognizer(tap)

        let swipe = TwoFingerSwipe(target: self, action: #selector(twoFingerSwipe(_:)))
        swipe.delaysTouchesEnded = false
        swipe.delegate = self
        view.addGestureRecognizer(swipe)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        pinch.delegate = self
        view.addGestureRecognizer(pinch)
        overviewPinch = pinch

        let zoomTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        zoomTap.numberOfTapsRequired = 2
        zoomTap.delegate = self
        view.addGestureRecognizer(zoomTap)
        doubleTap = zoomTap

        let outside = UITapGestureRecognizer(target: self, action: #selector(singleTapped))
        outside.cancelsTouchesInView = false
        outside.delaysTouchesEnded = false
        outside.delegate = self
        view.addGestureRecognizer(outside)
        dismissTap = outside

        for edge in [UIRectEdge.left, .right] {
            let pan = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgeSwiped(_:)))
            pan.edges = edge
            pan.delegate = self
            view.addGestureRecognizer(pan)
        }

        model.$zoomRequest.compactMap { $0 }.receive(on: RunLoop.main).sink { [weak self] point in
            self?.zoom(at: point)
            self?.model.zoomRequest = nil
        }.store(in: &cancellables)
    }

    // Swipe in from the left edge to go back, from the right edge to go forward.
    @objc private func edgeSwiped(_ g: UIScreenEdgePanGestureRecognizer) {
        guard g.state == .ended else { return }
        let dx = g.translation(in: view).x
        if g.edges == .left, dx > 50 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            model.goBack()
        } else if g.edges == .right, dx < -50 {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            model.goForward()
        }
    }

    private weak var doubleTap: UITapGestureRecognizer?
    private weak var dismissTap: UITapGestureRecognizer?

    // Any one-finger tap on the page closes the bubble; the tap still reaches the page.
    @objc private func singleTapped() { model.hideBubbleForTap() }

    // Double tap shows the quick-action bubble. Zoom is one of its buttons.
    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        model.showBubble(at: g.location(in: view))
    }

    /// The old double-tap zoom: zoom in on the point, or back out if already zoomed.
    func zoom(at point: CGPoint) {
        guard let scroll = model.currentTab?.webView.scrollView else { return }
        let fit = scroll.minimumZoomScale
        if scroll.zoomScale > fit * 1.05 {
            scroll.setZoomScale(fit, animated: true)
            return
        }
        let target = min(scroll.maximumZoomScale, fit * 2.2)
        guard target > fit * 1.05 else { return }
        let touch = view.convert(point, to: scroll)
        let centre = CGPoint(x: touch.x / scroll.zoomScale, y: touch.y / scroll.zoomScale)
        let size = CGSize(width: scroll.bounds.width / target, height: scroll.bounds.height / target)
        scroll.zoom(to: CGRect(x: centre.x - size.width / 2, y: centre.y - size.height / 2,
                               width: size.width, height: size.height), animated: true)
    }

    @objc private func pageScrolled() { model.hideBubble() }

    private weak var overviewPinch: UIPinchGestureRecognizer?
    private var pinchArmed = false

    // Pinching in on a page that is already fully zoomed out opens the tab overview.
    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        switch g.state {
        case .began:
            let scroll = model.currentTab?.webView.scrollView
            pinchArmed = scroll.map { $0.zoomScale <= $0.minimumZoomScale * 1.01 } ?? true
        case .changed where pinchArmed && g.scale < 0.72:
            pinchArmed = false
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            model.openOverview()
        default:
            break
        }
    }

    func show(_ webView: WKWebView?) {
        guard shown !== webView else { return }
        shown?.endEditing(true)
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
        if !scrollWatched.contains(webView) {
            scrollWatched.add(webView)
            webView.scrollView.panGestureRecognizer.addTarget(self, action: #selector(pageScrolled))
        }
    }

    @objc private func twoFingerTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        model.togglePanel()
    }

    @objc private func twoFingerSwipe(_ g: TwoFingerSwipe) {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        switch g.direction {
        case .left: model.cycleTab(1)
        case .right: model.cycleTab(-1)
        case .up: model.openPanel()
        case .down: model.reload()
        default: break
        }
    }

    // Give the panel tap priority over the web view's two-finger zoom-out tap.
    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        // The dismiss tap never waits on, or holds up, anything.
        if g === dismissTap || other === dismissTap { return false }
        // Ours replaces the web view's own double-tap zoom, so the two never both fire.
        if g === doubleTap, let tap = other as? UITapGestureRecognizer,
           tap.numberOfTapsRequired == 2, tap.numberOfTouchesRequired == 1 { return true }
        return g is UITapGestureRecognizer && (other as? UITapGestureRecognizer)?.numberOfTouchesRequired == 2
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        false
    }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        if g === dismissTap || other === dismissTap { return true }
        // The overview pinch only watches; it never takes zoom away from the page.
        if g === overviewPinch || other === overviewPinch { return true }
        if other is UIPinchGestureRecognizer || other is UIScreenEdgePanGestureRecognizer { return false }
        if let tap = other as? UITapGestureRecognizer, tap.numberOfTouchesRequired == 2 { return false }
        return other.view !== view
    }
}

/// A swipe needs both fingers moving together. A moving pinch can have the same
/// centre velocity as a swipe, so check the displacement of each finger.
private final class TwoFingerSwipe: UIGestureRecognizer {
    private var starts: [UITouch: CGPoint] = [:]
    private var startTime: TimeInterval = 0
    private(set) var direction: UISwipeGestureRecognizer.Direction = []

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if starts.isEmpty { startTime = event.timestamp }
        for touch in touches { starts[touch] = touch.location(in: view) }
        if starts.count > 2 || event.timestamp - startTime > 0.15 { state = .failed }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard event.timestamp - startTime < 0.5 else { state = .failed; return }
        let moves = starts.map { touch, start in
            let point = touch.location(in: view)
            return CGPoint(x: point.x - start.x, y: point.y - start.y)
        }
        guard moves.count == 2 else {
            if let move = moves.first, hypot(move.x, move.y) > 10 { state = .failed }
            return
        }
        let a = moves[0], b = moves[1]
        guard hypot(a.x - b.x, a.y - b.y) < 22 else { state = .failed; return }
        let x = (a.x + b.x) / 2, y = (a.y + b.y) / 2
        guard max(abs(x), abs(y)) >= 48 else { return }
        if abs(x) > 1.5 * abs(y) {
            direction = x < 0 ? .left : .right
        } else if abs(y) > 1.5 * abs(x) {
            direction = y < 0 ? .up : .down
        } else {
            state = .failed
            return
        }
        state = .recognized
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible { state = .failed }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .cancelled
    }

    override func reset() {
        super.reset()
        starts.removeAll()
        direction = []
    }
}
