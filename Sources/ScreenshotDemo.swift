#if DEBUG
import Foundation

/// Debug-only launch arguments for taking App Store screenshots in the simulator, where
/// two-finger gestures can't be performed:
///   -demoURLs "https://a.example https://b.example"   open these as the only tabs
///   -demo panel | tabs                                 then open the menu or the tab view
extension BrowserModel {
    func runScreenshotDemo() async {
        let args = UserDefaults.standard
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
            select(tabs[min(1, tabs.count - 1)])
            try? await Task.sleep(for: .seconds(2))
        }
        switch args.string(forKey: "demo") {
        case "panel": openPanel()
        case "tabs": openOverview()
        default: break
        }
    }
}
#endif
