import SwiftUI
import WatchConnectivity

/// Apple Watch remote for FullSurfer on the phone: arrow keys for slides, tab switching
/// and reload. FullSurfer needs to be open on the phone.
@main
struct FullSurferWatchApp: App {
    var body: some Scene {
        WindowGroup { RemoteView() }
    }
}

struct RemoteView: View {
    @StateObject private var remote = Remote()

    var body: some View {
        VStack(spacing: 6) {
            Text(remote.status)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            HStack(spacing: 6) {
                key("chevron.left", "left", tall: true)
                key("chevron.right", "right", tall: true)
            }
            HStack(spacing: 6) {
                key("rectangle.lefthalf.inset.filled.arrow.left", "prevTab")
                key("arrow.clockwise", "reload")
                key("rectangle.righthalf.inset.filled.arrow.right", "nextTab")
            }
        }
        .padding(.horizontal, 4)
    }

    private func key(_ symbol: String, _ cmd: String, tall: Bool = false) -> some View {
        Button { remote.send(cmd) } label: {
            Image(systemName: symbol)
                .font(tall ? .title2.weight(.semibold) : .body)
                .frame(maxWidth: .infinity, minHeight: tall ? 78 : 40)
        }
        .tint(tall ? Color(red: 0.76, green: 0.36, blue: 0.20) : .gray)
    }
}

@MainActor
final class Remote: NSObject, ObservableObject, WCSessionDelegate {
    @Published var status = "FullSurfer"

    override init() {
        super.init()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ cmd: String) {
        WKInterfaceDevice.current().play(.click)
        guard WCSession.default.isReachable else {
            status = "Open FullSurfer on your phone"
            return
        }
        WCSession.default.sendMessage(["cmd": cmd], replyHandler: { reply in
            let title = reply["title"] as? String ?? ""
            Task { @MainActor in self.status = title.isEmpty ? "FullSurfer" : title }
        }, errorHandler: { _ in
            Task { @MainActor in self.status = "Phone not reachable" }
        })
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
}
