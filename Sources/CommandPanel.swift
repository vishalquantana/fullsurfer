import SwiftUI
import WebKit

struct CommandPanel: View {
    @EnvironmentObject var model: BrowserModel
    @State private var address = ""
    @State private var showCredits = false
    @State private var editingNewTab: UUID?
    @State private var contentHeight: CGFloat?
    @FocusState private var addressFocused: Bool

    var body: some View {
        // Keep one text field mounted as the keyboard changes the available height.
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: 640, maxHeight: contentHeight)
        .background(Theme.navy.opacity(0.97), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .onChange(of: model.currentTab?.id, initial: true) { _, id in
            address = id == editingNewTab ? "" : model.currentTab?.url?.absoluteString ?? ""
            editingNewTab = nil
        }
        .onChange(of: model.currentTab?.url) { _, url in
            if !addressFocused { address = url?.absoluteString ?? "" }
        }
    }

    private var content: some View {
        VStack(spacing: 14) {
            Capsule().fill(.white.opacity(0.3)).frame(width: 36, height: 4)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .gesture(DragGesture().onEnded { if $0.translation.height > 60 { model.closePanel() } })

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("FullSurfer")
                    .font(.system(.headline, design: .serif).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Text("by Quantana")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity)

            addressBar
            controls
            tools
            textSize
            favourites
            tabStrip

            Text("2-finger tap: this panel  ·  double tap: quick actions  ·  2-finger swipe ←/→: tabs  ·  ↓: reload  ·  pinch in: all tabs  ·  edge swipe: back/forward")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.45))
                .multilineTextAlignment(.center)

            Button("Open-source credits") { showCredits = true }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.5))
                .sheet(isPresented: $showCredits) { CreditsSheet() }
        }
        .padding(16)
    }

    private var addressBar: some View {
        HStack(spacing: 10) {
            if model.currentTab?.isPrivate == true {
                Label("Private", systemImage: "eye.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.privatePurple)
                    .labelStyle(.titleAndIcon)
            } else {
                Image(systemName: "globe").foregroundStyle(.white.opacity(0.5))
            }
            TextField("Search or enter address", text: $address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.webSearch)
                .submitLabel(.go)
                .focused($addressFocused)
                .onSubmit { model.go(address) }
            if !address.isEmpty {
                Button { address = ""; addressFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 46)
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var controls: some View {
        let wv = model.currentTab?.webView
        return HStack(spacing: 0) {
            control("chevron.left", enabled: wv?.canGoBack ?? false) { wv?.goBack(); model.closePanel() }
            control("chevron.right", enabled: wv?.canGoForward ?? false) { wv?.goForward(); model.closePanel() }
            control("arrow.clockwise") { model.reload(); model.closePanel() }
            control("plus") {
                model.newTab()
                editingNewTab = model.currentTab?.id
                address = ""
                addressFocused = true
            }
            .contextMenu {
                Button("New private tab", systemImage: "eye.slash") { model.newPrivateTab(); model.closePanel() }
            }
            control("square.on.square") { model.openOverview() }
        }
    }

    private var tools: some View {
        HStack(spacing: 0) {
            control(siteModeSymbol) { model.cycleSiteMode() }
            control(model.blockAds ? "shield.lefthalf.filled" : "shield.slash") { model.toggleAds() }
            if model.blockAds {
                control(model.currentSiteUnblocked ? "shield.slash" : "checkmark.shield") {
                    model.toggleBlockingForCurrentSite()
                }
            }
            control(model.tapKeys ? "arrow.left.and.right.square.fill" : "arrow.left.and.right.square") {
                model.toggleTapKeys()
            }
            control(model.openCopiedLinks ? "doc.on.clipboard.fill" : "doc.on.clipboard") {
                model.toggleOpenCopiedLinks()
            }
            control("doc.text.magnifyingglass") { model.find() }
            control("square.and.arrow.up") { share() }
        }
    }

    // Text size for this site: smaller, reset, larger.
    private var textSize: some View {
        HStack(spacing: 0) {
            control("textformat.size.smaller") { model.stepTextSize(-1) }
            Button { model.stepTextSize(0) } label: {
                Text("\(Int((model.currentTextSize * 100).rounded()))%")
                    .font(.system(.subheadline, design: .monospaced).weight(.medium))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.white.opacity(0.9))
            control("textformat.size.larger") { model.stepTextSize(1) }
        }
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var siteModeSymbol: String {
        switch model.siteMode {
        case .auto: return "a.circle"
        case .desktop: return "desktopcomputer"
        case .mobile: return "iphone"
        }
    }

    private func control(_ symbol: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .foregroundStyle(.white.opacity(enabled ? 0.9 : 0.25))
        .disabled(!enabled)
    }

    private var favourites: some View {
        HStack(spacing: 8) {
            ForEach(model.favourites) { fav in
                Button { model.go(fav.url) } label: {
                    VStack(spacing: 6) {
                        Image(systemName: fav.symbol).font(.system(size: 18))
                        Text(fav.title).font(.caption2.weight(.medium)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .background(
                        fav.title == "Home" ? Theme.rust.opacity(0.85) : .white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                }
                .foregroundStyle(.white)
                .contextMenu {
                    if fav.title == "Home" {
                        Button("Use this page as Home", systemImage: "house") { model.setHomeToCurrentPage() }
                        Button("Reset Home", systemImage: "arrow.counterclockwise") { model.resetHome() }
                    }
                }
            }
        }
    }

    private var tabStrip: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.tabs) { tab in
                        let active = tab.id == model.currentTab?.id
                        HStack(spacing: 8) {
                            Text(tab.title)
                                .font(.footnote.weight(active ? .semibold : .regular))
                                .lineLimit(1)
                                .frame(maxWidth: 150, alignment: .leading)
                                .contentShape(Rectangle())
                                .onTapGesture { model.select(tab) }
                            Button { model.closeTab(tab) } label: {
                                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                                    .frame(width: 24, height: 24)
                            }
                            .foregroundStyle(.white.opacity(0.5))
                        }
                        .padding(.leading, 12)
                        .padding(.trailing, 4)
                        .frame(height: 36)
                        .background((tab.isPrivate ? Theme.privatePurple : .white).opacity(active ? 0.24 : 0.1), in: Capsule())
                        .overlay(Capsule().stroke(active ? Theme.rust : .clear, lineWidth: 1))
                        .foregroundStyle(.white)
                    }
                }
            }
            .onChange(of: model.currentTab?.id, initial: true) { _, id in
                if let id { reader.scrollTo(id, anchor: .center) }
            }
        }
    }

    private func share() {
        guard let url = model.currentTab?.webView.url,
              let root = model.currentTab?.webView.window?.rootViewController else { return }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = root.view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.maxY - 80, width: 1, height: 1)
        root.present(sheet, animated: true)
    }
}
