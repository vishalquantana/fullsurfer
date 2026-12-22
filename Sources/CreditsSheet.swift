import SwiftUI

struct CreditsSheet: View {
    private let credits: [(String, String, String)] = [
        ("EasyList and EasyPrivacy", "Ad and tracker lists. CC BY-SA 3.0.", "https://easylist.to"),
        ("DuckDuckGo autoconsent", "Declines cookie banners. MPL 2.0.", "https://github.com/duckduckgo/autoconsent"),
        ("Mozilla Readability", "Reader mode. Apache 2.0.", "https://github.com/mozilla/readability"),
    ]

    var body: some View {
        NavigationStack {
            List(credits, id: \.0) { name, what, link in
                Link(destination: URL(string: link)!) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.headline)
                        Text(what).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Open-source credits")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium])
    }
}
