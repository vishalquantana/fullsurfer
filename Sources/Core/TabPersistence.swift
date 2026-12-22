import Foundation

/// What gets written to UserDefaults for the tab list. Private tabs are never saved.
enum TabPersistence {
    struct Entry {
        let url: String
        let id: String
        let isPrivate: Bool
    }

    static func saved(_ entries: [Entry], current: Int) -> (urls: [String], ids: [String], current: Int) {
        let kept = entries.enumerated().filter { !$0.element.isPrivate }
        // The selected tab, or the nearest normal tab before it.
        let selected = kept.lastIndex { $0.offset <= current } ?? 0
        return (kept.map(\.element.url), kept.map(\.element.id), selected)
    }
}
