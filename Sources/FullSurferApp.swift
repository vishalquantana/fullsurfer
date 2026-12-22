import SwiftUI

@main
struct FullSurferApp: App {
    @StateObject private var model = BrowserModel()

    var body: some Scene {
        WindowGroup {
            BrowserScreen()
                .environmentObject(model)
                .preferredColorScheme(.dark)
        }
    }
}

struct BrowserScreen: View {
    @EnvironmentObject var model: BrowserModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("seenGestureHint") private var seenGestureHint = false
    @State private var watchLink: WatchLink?

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.ignoresSafeArea()

            WebContainer(model: model)
                .ignoresSafeArea(.container)
                .allowsHitTesting(!model.panelOpen && !model.overviewOpen)

            if let article = model.reader {
                ReaderView(article: article)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .allowsHitTesting(!model.panelOpen)
            }

            // Thin load progress line along the very top edge.
            if model.isLoading {
                VStack {
                    GeometryReader { geo in
                        Rectangle()
                            .fill(Theme.rust)
                            .frame(width: geo.size.width * model.progress, height: 2)
                    }
                    .frame(height: 2)
                    Spacer()
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            if model.panelOpen {
                Color.black.opacity(0.35)
                    .ignoresSafeArea()
                    .onTapGesture { model.closePanel() }
                    .transition(.opacity)

                CommandPanel()
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if model.overviewOpen {
                TabOverview()
                    .transition(.opacity.combined(with: .scale(scale: 1.08)))
            } else {
                // Fallback handle: always works even if a page eats the gestures.
                HStack {
                    Spacer()
                    Circle()
                        .fill(.white.opacity(0.18))
                        .overlay(Circle().stroke(.black.opacity(0.25), lineWidth: 1))
                        .frame(width: 14, height: 14)
                        .padding(16)
                        .contentShape(Rectangle())
                        .onTapGesture { model.openPanel() }
                }
                .padding(.bottom, 6)
            }

            if !seenGestureHint {
                GestureHint { seenGestureHint = true }
                    .transition(.opacity)
            }

            if let toast = model.toast {
                VStack {
                    Text(toast)
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(.top, 14)
                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            // Only the capsule takes touches; outside taps and scrolls are seen by UIKit
            // recognizers in WebContainer and ReaderView, so the page keeps working.
            GeometryReader { geo in
                if let tap = model.bubble, !model.panelOpen, !model.overviewOpen {
                    ActionBubble(tap: tap, bounds: CGRect(origin: .zero, size: geo.size))
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(model.bubble != nil)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: model.panelOpen)
        .animation(.spring(response: 0.35, dampingFraction: 0.88), value: model.overviewOpen)
        .animation(.easeOut(duration: 0.2), value: model.toast)
        .animation(.easeOut(duration: 0.2), value: model.reader)
        .animation(.easeOut(duration: 0.18), value: model.bubble)
        .animation(.easeOut(duration: 0.25), value: seenGestureHint)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        #if DEBUG
        .task { await model.runScreenshotDemo() }
        #endif
        .onOpenURL { model.openShared($0) }
        .onAppear { if watchLink == nil { watchLink = WatchLink(model: model) } }
        .onChange(of: scenePhase, initial: true) { _, phase in
            if phase == .active { model.openCopiedLink() } else { model.save() }
        }
    }
}

enum Theme {
    static let rust = Color(red: 0.76, green: 0.36, blue: 0.20)
    static let privatePurple = Color(red: 0.58, green: 0.42, blue: 0.95)
    static let navy = Color(red: 0.07, green: 0.11, blue: 0.20)
}
