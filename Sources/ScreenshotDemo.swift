#if DEBUG
import UIKit

/// Debug-only launch arguments for taking App Store screenshots in the simulator, where
/// two-finger gestures can't be performed:
///   -demoURLs "https://a.example https://b.example"   open these as the only tabs
///   -demo panel | tabs | reader | bubble        then open the menu, tab view, reader or bubble
///   -demoPrivate YES                                   also open a private tab (for the tab view)
///   -demoLandscape YES                                 lay out landscape, drawn turned 90° (rotate the capture back)
///   -demoScroll 700                                    scroll the shown page down this many points first
///   -demoSize 951x669                                  lay out at this size in points, pinned top-left
///                                                      (the Duo's inner display, which the simulator can't unfold to)
extension BrowserModel {
    func runScreenshotDemo() async {
        let args = UserDefaults.standard
        // The simulator can't be rotated from the command line, so turn the window instead.
        if args.bool(forKey: "demoLandscape"),
           let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let window = scene.windows.first, let root = window.rootViewController?.view {
            let size = window.bounds.size
            root.transform = CGAffineTransform(rotationAngle: .pi / 2)
            root.bounds = CGRect(x: 0, y: 0, width: size.height, height: size.width)
            root.center = CGPoint(x: size.width / 2, y: size.height / 2)
            try? await Task.sleep(for: .seconds(1))
        }
        var demoRect = UIScreen.main.bounds
        if let spec = args.string(forKey: "demoSize")?.split(separator: "x").compactMap({ Double($0) }), spec.count == 2,
           let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let window = scene.windows.first, let root = window.rootViewController?.view {
            demoRect = CGRect(x: 0, y: 0, width: spec[0], height: spec[1])
            window.backgroundColor = .black
            root.bounds = demoRect
            root.center = CGPoint(x: demoRect.midX, y: demoRect.midY)
            try? await Task.sleep(for: .seconds(1))
        }
        let urls = (args.string(forKey: "demoURLs") ?? "").split(separator: " ").compactMap { URL(string: String($0)) }
        if !urls.isEmpty {
            for tab in tabs { closeTab(tab) }
            for url in urls { go(url.absoluteString); newTab() }
            closeTab(tabs[tabs.count - 1])
            // Visit each tab long enough for its page to load and its preview to be taken.
            for tab in tabs {
                select(tab)
                try? await Task.sleep(for: .seconds(6))
            }
            if args.bool(forKey: "demoPrivate") { newPrivateTab() }
            else { select(tabs[min(1, tabs.count - 1)]) }
            try? await Task.sleep(for: .seconds(2))
        }
        let scrollBy = args.double(forKey: "demoScroll")
        if scrollBy > 0, let wv = currentTab?.webView {
            wv.scrollView.setContentOffset(CGPoint(x: 0, y: scrollBy), animated: false)
            try? await Task.sleep(for: .seconds(1))
        }
        switch args.string(forKey: "demo") {
        case "panel": openPanel()
        case "tabs": openOverview()
        case "reader": toggleReader()
        case "bubble": pinBubble(at: CGPoint(x: demoRect.midX, y: demoRect.midY))
        default: break
        }
    }
}
#endif
