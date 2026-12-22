# FullSurfer 1.1: real blocking, private tabs, reader mode, per-site blocking, double-tap bubble

Date: 22 Dec 2026. Inspired by Browsa (browsa.app), adapted to FullSurfer's rule: **nothing on screen by default.**

## Goals

1. Block ads, trackers and cookie banners properly, on the device, with no network calls of our own.
2. Private tabs whose cookies and storage vanish when the last private tab closes.
3. Reader mode: just the words and pictures.
4. Turn blocking off for one site when it breaks.
5. All four reachable from a **one-finger double tap**, which shows a small action bubble. The page stays chrome-free until then.

Out of scope: Spaces, history, suggestions, sync, remote rule updates.

## 1. Double-tap action bubble (replaces double-tap zoom)

- The existing `zoomTap` recognizer in `WebContainer.swift` keeps its priority rules (it still replaces WebKit's own double-tap zoom). Its action now opens the bubble instead of zooming.
- New `ActionBubble.swift` (SwiftUI) is drawn on top of `WebContainer` in `FullSurferApp.swift`. It shows four round 52pt buttons in a short horizontal capsule with `.ultraThinMaterial`, centred on the tap point and clamped 12pt inside the safe screen bounds. If the tap is in the top 120pt, the capsule sits below the finger; otherwise it sits above it.
  1. **Reader** (`text.page` / `text.page.slash` when reader is showing)
  2. **Private tab** (`eye.slash`): opens a new private tab on Home. If the current tab is already private, the button reads "New private tab".
  3. **Blocking for this site** (`shield.lefthalf.filled` / `shield.slash`): toggles the current host's exception and reloads.
  4. **Zoom** (`plus.magnifyingglass` / `minus.magnifyingglass`): runs the old zoom logic at the stored tap point.
- Each button has a short caption under its icon (11pt), so the bubble explains itself without a hint screen.
- The bubble dismisses on any button press, a tap outside it, a scroll, or 4 seconds of no touch. It appears with a 0.18s scale and fade from the tap point. With Reduce Motion on, it uses a plain fade.
- `BrowserModel` gets `@Published var bubble: CGPoint?`. Setting it to nil hides the bubble.
- Pinch zoom on the page is unchanged.
- Update `GestureHint.swift`, the README gestures table, the store listing text and the support page: "Double tap: quick actions (reader, private tab, blocking, zoom)".

## 2. Real blocking

**Lists.** A new build-time tool, `Tools/build-blocklists.swift`, run by hand rather than on every build, downloads EasyList and EasyPrivacy. The lists are dual-licensed GPL 3 or CC BY-SA 3.0; we use CC BY-SA and attribute them. The tool converts the subset that WebKit can express:
- `||domain^` network rules become a `block` action with `load-type: third-party` (plus `$third-party`/first-party options where the list says so).
- Generic `##selector` element-hiding rules become one `css-display-none` rule per batch of 200 selectors.
- Rules with options we can't express are skipped: `$redirect`, `$csp`, scriptlets, `$removeparam` and regex rules.
- Each output file stays under WebKit's 150,000-rule limit. If needed, the tool splits into `ads-1.json`, `ads-2.json` and so on.

The tool writes `Resources/Blocklists/*.json` and a `Resources/Blocklists/VERSION` file (date plus counts). Both are committed, so building the app never needs the network.

**Compile and apply.** `compileAdRules()` compiles every bundled JSON with identifier `<file>-<VERSION>`. If an identifier is already compiled, `lookUpContentRuleList` reuses it, so the first launch after an update compiles once and later launches are instant. Lists are added to every tab's `userContentController` when `blockAds` is on, as they are today. The old `AdDomains` list is deleted.

**Cookie banners.** Vendor DuckDuckGo's `@duckduckgo/autoconsent` (MPL 2.0) browser bundle into `Resources/autoconsent/`, with its rules file. Inject it as a `WKUserScript` at document start in all frames. A `WKScriptMessageHandlerWithReply` named `autoconsent` implements the host side of its message protocol:
- `init` returns the config with `{enabled: true, autoAction: "optOut", disabledCmps: [], enablePrehide: true, detectRetries: 20}` and the rules.
- `eval` always returns `false`, so rules that need eval simply don't match; cosmetic and click rules still work.
- Every other message type is acknowledged and ignored.

The plan step must check the exact bundle file and message names against the vendored version's README before writing the bridge. Cookie-banner handling follows `blockAds` and the per-site exception.

## 3. Per-site exception

- `UserDefaults["unblockedHosts"]: [String]` stores registrable-ish hosts, with a leading `www.` stripped.
- Blocking is decided per tab (revised in final review: WebKit runs each rule list on its own, so an `ignore-previous-rules` list cannot cancel the block lists). Before each main-frame http(s) navigation, the tab's controller gets the block lists only if `blockAds` is on and the target host is not excepted; an excepted site gets none. Toggling updates the hosts, re-applies every tab's lists and reloads. Changes made in a private tab live in memory only, on top of the saved list.
- The autoconsent script reads `window.__fsUnblocked`, injected per navigation from the host check, and exits early when it is set.
- Toggling flashes "Blocking off for example.com" or "Blocking on for example.com" and reloads the tab.
- The command panel gets the same toggle as a control next to the existing ads toggle, shown only when the global ads setting is on.

## 4. Private tabs

- `Tab` gets `let isPrivate: Bool`.
- `BrowserModel` holds `privateStore: WKWebsiteDataStore?`, created lazily with `.nonPersistent()` and shared by all private tabs. `makeWebView(private:)` uses it.
- Private tabs are **never saved**: they are skipped in tab persistence (`tabs`/`tabIDs`/`current`), and no snapshot is ever written to disk for them. Their snapshot stays in memory for the curved tab view.
- When the last private tab closes, set `privateStore = nil`, so the next private tab gets a fresh store.
- The cue that a tab is private shows only where browser UI already exists. Nothing appears on the page.
  - Command panel: the address field shows a small `eye.slash` and the word "Private", and private rows in the tab list are tinted purple.
  - Curved tab view: private cards get a 2pt purple border and an `eye.slash` badge.
  - A toast "Private tab" appears when you switch into one.
- Copied-link auto-open and the share extension always open normal tabs.
- The command panel's "+" button gets a context menu (long press) with "New private tab".

## 5. Reader mode

- Vendor Mozilla `Readability.js` (Apache 2.0) into `Resources/reader/` with a `reader.css`. The stylesheet uses serif body text, a 66ch measure, light and dark themes via `prefers-color-scheme`, and images capped at 100% width.
- `toggleReader()`:
  1. Evaluates Readability on `document.cloneNode(true)` in the current tab.
  2. If the result is null or under 500 characters, flashes "No article on this page" and stops.
  3. Otherwise sets `readerArticle = ReaderArticle(title, byline, html, url)` on the current tab.
- `ReaderView.swift` is a full-screen overlay with its own lightweight `WKWebView`. It loads the article via `loadHTMLString(_, baseURL: pageURL)` with JavaScript off (`allowsContentJavaScript = false`). It applies the site's text size from the existing per-site text sizes.
  - Links tapped in reader close the reader and open in the tab.
  - Swiping in from the left edge or using the bubble's Reader button closes it. The two-finger tap still opens the panel above it.
- The reader state belongs to a tab and clears on navigation.

## 6. Credits

The command panel's overflow menu gets an **Open-source credits** item. It opens a sheet listing:
- EasyList and EasyPrivacy (CC BY-SA 3.0, with links)
- DuckDuckGo autoconsent (MPL 2.0)
- Mozilla Readability (Apache 2.0)

The same list goes into the README, `site/public/support.html` and the privacy page. The privacy page is updated to say that blocking, cookie-banner declining and reader mode all run on the device, and that the app downloads no rule updates.

## Versioning

`MARKETING_VERSION` 1.1, build 5, for all three targets in `project.yml`.

## Testing and verification

- Add a unit-test target `FullSurferTests` in `project.yml` for pure logic:
  - Blocklist line conversion (fixture lines in, JSON rules out, skipped options really skipped). The converter's core is a plain Swift file shared with the tool.
  - Exception host matching and the private overlay.
  - Bubble position clamping.
  - Private tabs excluded from persistence.
- Run `xcodebuild test` on a simulator.
- Simulator smoke test with screenshots for the website: bubble open over a page, reader view, a private tab in the curved tab view, and a news site before and after blocking.
- Then build and install on the Duo, per memory, and commit and push to GitHub after a private-ID scan.
- Manual checks on the Duo:
  - The double tap doesn't fire during fast scrolling.
  - A cookie banner on a known EU site (e.g. bbc.com, theguardian.com) is declined.
  - Private cookies are gone after closing the last private tab.
  - The reader works on a Wikipedia article.
