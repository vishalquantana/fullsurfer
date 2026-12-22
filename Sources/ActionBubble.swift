import SwiftUI

/// Quick actions, shown only after a one-finger double tap. Nothing else ever sits on the page.
struct ActionBubble: View {
    @EnvironmentObject var model: BrowserModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let tap: CGPoint
    let bounds: CGRect

    private static let buttonWidth: CGFloat = 66
    private static let spacing: CGFloat = 4
    private static let inset: CGFloat = 8

    // Zoom would act on the hidden page behind the reader, so it is left out there.
    private var showsBlocking: Bool { model.blockAds }
    private var showsZoom: Bool { model.reader == nil }

    /// The capsule's real width: 292 (BubbleLayout.size) with all four buttons.
    private var width: CGFloat {
        let n = CGFloat(2 + (showsBlocking ? 1 : 0) + (showsZoom ? 1 : 0))
        return n * Self.buttonWidth + (n - 1) * Self.spacing + 2 * Self.inset
    }

    /// Grow out of the finger: the tap point relative to the capsule's own frame.
    private func anchor(centre: CGPoint) -> UnitPoint {
        let h = BubbleLayout.size.height
        let x = (tap.x - (centre.x - width / 2)) / width
        let y = (tap.y - (centre.y - h / 2)) / h
        return UnitPoint(x: min(max(x, 0), 1), y: min(max(y, 0), 1))
    }

    var body: some View {
        let centre = BubbleLayout.centre(tap: tap, in: bounds)
        HStack(spacing: Self.spacing) {
            action(model.reader == nil ? "text.page" : "text.page.slash",
                   model.reader == nil ? "Reader" : "Close") { model.toggleReader() }
            action("eye.slash", model.currentTab?.isPrivate == true ? "New private" : "Private") { model.newPrivateTab() }
            if showsBlocking {
                action(model.currentSiteUnblocked ? "shield.slash" : "shield.lefthalf.filled",
                       model.currentSiteUnblocked ? "Block here" : "Allow here") { model.toggleBlockingForCurrentSite() }
            }
            if showsZoom {
                action(model.pageIsZoomed ? "minus.magnifyingglass" : "plus.magnifyingglass",
                       model.pageIsZoomed ? "Zoom out" : "Zoom") { model.zoomRequest = tap }
            }
        }
        .padding(.horizontal, Self.inset)
        .frame(width: width, height: BubbleLayout.size.height)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
        .contentShape(Capsule())
        .shadow(color: .black.opacity(0.35), radius: 16, y: 6)
        .position(centre)
        .transition(reduceMotion ? .opacity
                    : .scale(scale: 0.6, anchor: anchor(centre: centre)).combined(with: .opacity))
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
            .frame(width: Self.buttonWidth, height: 62)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.white)
        .accessibilityLabel(title)
    }
}
