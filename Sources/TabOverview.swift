import SwiftUI

/// Tabs laid out along the inside of a curved wall: the centre card faces you,
/// neighbours angle inward and come forward as they near the screen edges.
struct TabOverview: View {
    @EnvironmentObject var model: BrowserModel
    @State private var focused: Tab.ID?

    var body: some View {
        GeometryReader { geo in
            // Narrow enough that neighbours show on either side, short enough to leave room
            // for the title, reflection and buttons on a tall phone.
            let cardH = min(geo.size.width * (geo.size.width > 500 ? 0.40 : 0.46) * geo.size.height
                            / max(geo.size.width, 1), geo.size.height * 0.52)
            let cardW = cardH * geo.size.width / max(geo.size.height, 1)

            ZStack {
                LinearGradient(colors: [Theme.navy, .black], startPoint: .top, endPoint: .bottom)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 18) {
                        ForEach(model.tabs) { tab in
                            TabCard(tab: tab, active: tab.id == model.currentTab?.id,
                                    width: cardW, height: cardH)
                                .visualEffect { content, proxy in
                                    let frame = proxy.frame(in: .scrollView(axis: .horizontal))
                                    let half = (proxy.bounds(of: .scrollView(axis: .horizontal))?.width ?? 1) / 2
                                    let t = max(-1.6, min(1.6, (frame.midX - half) / max(half, 1)))
                                    return content
                                        .scaleEffect(1 + abs(t) * 0.14)
                                        .rotation3DEffect(.degrees(-t * 46), axis: (x: 0, y: 1, z: 0),
                                                          perspective: 0.75)
                                }
                                .id(tab.id)
                        }
                    }
                    .scrollTargetLayout()
                    .frame(height: geo.size.height)
                    .background(Color.clear.contentShape(Rectangle()).onTapGesture { model.closeOverview() })
                }
                .contentMargins(.horizontal, (geo.size.width - cardW) / 2, for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $focused, anchor: .center)
                .scrollClipDisabled()

                VStack {
                    Text("\(model.tabs.count) tab\(model.tabs.count == 1 ? "" : "s")")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.top, 28)
                    Spacer()
                    HStack(spacing: 12) {
                        pill("plus", "New tab") {
                            model.newTab()
                            model.closeOverview()
                        }
                        pill("checkmark", "Done") { model.closeOverview() }
                    }
                    .padding(.bottom, 30)
                }
            }
        }
        .ignoresSafeArea()
        .onAppear { focused = model.currentTab?.id }
    }

    private func pill(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 18)
                .frame(height: 44)
                .background(.white.opacity(0.1), in: Capsule())
                .overlay(Capsule().stroke(.white.opacity(0.14), lineWidth: 1))
        }
        .foregroundStyle(.white)
    }
}

private struct TabCard: View {
    @EnvironmentObject var model: BrowserModel
    let tab: Tab
    let active: Bool
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        VStack(spacing: 10) {
            face
                .frame(width: width, height: height)
                .clipShape(shape)
                .overlay(shape.stroke(active ? Theme.rust : tab.isPrivate ? Theme.privatePurple : .white.opacity(0.16),
                                      lineWidth: active || tab.isPrivate ? 2 : 1))
                .overlay(alignment: .topLeading) {
                    if tab.isPrivate {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(Theme.privatePurple.opacity(0.85), in: Circle())
                            .foregroundStyle(.white)
                            .padding(8)
                    }
                }
                .overlay(alignment: .topTrailing) {
                    Button { withAnimation(.spring(response: 0.3)) { model.closeTab(tab) } } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 30, height: 30)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                    .foregroundStyle(.white)
                    .padding(8)
                }
                .shadow(color: .black.opacity(0.6), radius: 18, y: 10)
                .onTapGesture {
                    model.select(tab)
                    model.closeOverview()
                }

            Text(tab.title)
                .font(.footnote.weight(active ? .semibold : .regular))
                .foregroundStyle(.white.opacity(active ? 0.95 : 0.65))
                .lineLimit(1)
                .frame(width: width)

            // Faint floor reflection to sell the depth.
            face
                .frame(width: width, height: height)
                .clipShape(shape)
                .scaleEffect(y: -1)
                .frame(height: height * 0.22, alignment: .top)
                .clipped()
                .mask(LinearGradient(colors: [.white.opacity(0.28), .clear], startPoint: .top, endPoint: .bottom))
                .allowsHitTesting(false)
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 16, style: .continuous) }

    @ViewBuilder private var face: some View {
        if let image = tab.snapshot {
            Image(uiImage: image)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            // Not loaded yet in this session.
            ZStack {
                Theme.navy
                VStack(spacing: 8) {
                    Image(systemName: "globe").font(.system(size: 26))
                    Text(tab.url?.host ?? "New tab").font(.caption).lineLimit(1)
                }
                .foregroundStyle(.white.opacity(0.5))
                .padding(12)
            }
        }
    }
}
