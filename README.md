# DuoBrowser

A full-screen web browser for iPhone, built for the large inner display of the iPhone Duo. The page gets every pixel: no toolbar, no status bar, no home indicator. Everything else lives behind two-finger gestures.

> **Status: early.** It builds and signs with Xcode 26.6, but has not yet been run on a device. Expect rough edges, and please open issues.

## Gestures

One-finger touches always go to the page, so sites behave as they do in any browser.

| Gesture | Action |
|---|---|
| Two-finger tap, or two-finger swipe up | Open the command panel |
| Two-finger swipe left / right | Next / previous tab |
| Two-finger swipe down | Reload |
| One-finger swipe from the left / right edge | Back / forward |
| Tap the small dot, bottom-right | Open the command panel (fallback if a page swallows the gestures) |

The bottom-edge and top-edge swipes are left to iOS (Home, Split View, Control Center, Notification Center).

The command panel has the address and search bar, back, forward, reload, a mobile/desktop site toggle, share, new tab, the tab strip and a few shortcuts. Open tabs are restored on relaunch.

## Build and install

You need a Mac with Xcode, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) and an Apple Developer account (a free one works).

1. Create `Local.xcconfig` next to `Config.xcconfig`:

   ```
   DEVELOPMENT_TEAM = YOURTEAMID
   PRODUCT_BUNDLE_IDENTIFIER = com.yourname.duobrowser
   DUO_HOME_HOST = example.com
   ```

   `DUO_HOME_HOST` is the site the app opens on first launch and for new tabs. Leave it out to use the default.

2. Generate the project and open it:

   ```
   xcodegen generate
   open DuoBrowser.xcodeproj
   ```

3. On the phone, turn on **Settings > Privacy & Security > Developer Mode** (it restarts, then asks you to confirm).

4. Connect the phone, pick it as the run destination and press Run.

### iPhone Duo note

Apps built with the iOS 26 SDK or earlier are reported to run as a centred box with black bars on the Duo's inner display. Build with Xcode 27 or later to fill the screen.

## Layout

- `Sources/DuoBrowserApp.swift`: app entry and the full-screen layout
- `Sources/BrowserModel.swift`: tabs, navigation, saved state
- `Sources/WebContainer.swift`: hosts the web view and the two-finger gestures
- `Sources/CommandPanel.swift`: the command panel

## License

MIT. See [LICENSE](LICENSE).
