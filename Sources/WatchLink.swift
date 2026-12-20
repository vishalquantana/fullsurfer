import WatchConnectivity

/// Receives commands from the Apple Watch remote and runs them on the browser.
/// Each command replies with the current tab's title so the watch can show it.
final class WatchLink: NSObject, WCSessionDelegate {
    private weak var model: BrowserModel?

    init(model: BrowserModel) {
        self.model = model
        super.init()
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        Task { @MainActor in
            guard let model = self.model else { return replyHandler([:]) }
            switch message["cmd"] as? String {
            case "left": model.pressArrow(right: false)
            case "right": model.pressArrow(right: true)
            case "prevTab": model.cycleTab(-1)
            case "nextTab": model.cycleTab(1)
            case "reload": model.reload()
            default: break
            }
            replyHandler(["title": model.currentTab?.title ?? "", "tabs": model.tabs.count])
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}
