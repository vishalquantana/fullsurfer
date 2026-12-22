import SwiftUI

/// Quick actions, shown only after a one-finger double tap. Nothing else ever sits on the page.
struct ActionBubble: View {
    @EnvironmentObject var model: BrowserModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tap: CGPoint
    let bounds: CGRect

    var body: some View {
        let centre = BubbleLayout.centre(tap: tap, in: bounds)
        ZStack {
            // A tap anywhere else dismisses.
            Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { model.hideBubble() }

            HStack(spacing: 4) {
                action(model.reader == nil ? "text.page" : "text.page.slash",
                       model.reader == nil ? "Reader" : "Close") { model.toggleReader() }
                action("eye.slash", model.currentTab?.isPrivate == true ? "New private" : "Private") { model.newPrivateTab() }
                if model.blockAds {
                    action(model.currentSiteUnblocked ? "shield.slash" : "shield.lefthalf.filled",
                           model.currentSiteUnblocked ? "Block here" : "Allow here") { model.toggleBlockingForCurrentSite() }
                }
                action(model.pageIsZoomed ? "minus.magnifyingglass" : "plus.magnifyingglass",
                       model.pageIsZoomed ? "Zoom out" : "Zoom") { model.zoomRequest = tap }
            }
            .padding(.horizontal, 8)
            .frame(height: BubbleLayout.size.height)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
            .position(centre)
            .transition(reduceMotion ? .opacity
                        : .scale(scale: 0.6, anchor: UnitPoint(x: tap.x / max(bounds.width, 1),
                                                                 y: tap.y / max(bounds.height, 1))).combined(with: .opacity))
        }
    }

    private func action(_ symbol: String, _ title: String, run: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            model.hideBubble()
            run()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 19, weight: .medium))
                Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .frame(width: 68, height: 62)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.white)
        .accessibilityLabel(title)
    }
}
