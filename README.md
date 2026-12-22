# FullSurfer

A full-screen web browser for iPhone, built for the large inner display of the iPhone Duo. The page gets every pixel: no toolbar, no status bar, no home indicator. Everything else lives behind two-finger gestures.

> **Status: early.** It runs on an iPhone Duo (iOS 27.2, built with Xcode 27.3) and has had light hands-on use on that one device. Expect rough edges, and please open issues.

## Gestures

One-finger touches always go to the page, so sites behave as they do in any browser.

| Gesture | Action |
|---|---|
| Two-finger tap, or two-finger swipe up | Open the command panel |
| Two-finger swipe left / right | Next / previous tab |
| Two-finger swipe down | Reload |
| Pinch in on a fully zoomed-out page | Open the curved tab view |
| Double tap | Quick actions: reader, private tab, blocking for this site, zoom |
| One-finger swipe from the left / right edge | Back / forward |
| Tap the small dot, bottom-right | Open the command panel (fallback if a page swallows the gestures) |

The bottom-edge and top-edge swipes are left to iOS (Home, Split View, Control Center, Notification Center).

## Features

- **Curved tab view.** Tabs are page snapshots laid out along the inside of a curved wall. Swipe along it, tap a card to switch, tap ✕ to close. Snapshots are kept across relaunches.
- **Text size per site.** Make a site's text smaller or larger from the command panel; the choice is remembered for that site.
- **Auto desktop sites.** Asks for the desktop site when the page is 600pt or wider (the Duo's inner display) and the mobile site otherwise. Can be forced to desktop or mobile. Applies on the next page load.
- **Side taps as arrow keys.** For presenting slides and demos: a tap in the left or right fifth of the page that lands on nothing interactive sends a left or right arrow key press. Off by default.
- **Ad, tracker and cookie-banner blocking.** EasyList and EasyPrivacy rules, bundled with the app and run by WebKit on the device. Cookie banners are declined for you (DuckDuckGo autoconsent). Nothing is downloaded at runtime. Regenerate the lists with `swiftc -O Tools/blocklists/main.swift Sources/Core/BlocklistConverter.swift -o /tmp/fs-blocklists && /tmp/fs-blocklists`.
- **Blocking off for one site.** Double tap, then Allow here, if a site breaks.
- **Private tabs.** Double tap, then Private, or long-press + in the menu. Cookies and storage are cleared when the last private tab closes. Private tabs are never saved.
- **Reader mode.** Double tap, then Reader. Just the words and pictures.
- **Copied links open by themselves.** Copy a link in any other app, switch to FullSurfer, and it opens in a new tab (or switches to the tab already showing it). iOS asks before an app reads the clipboard; choose **Allow** under Settings > Apps > FullSurfer > Paste from Other Apps to stop the prompt. Can be turned off in the menu.
- **Open from the share sheet.** In Safari or any other app, tap Share, then FullSurfer, and the page opens in a new tab.
- **Apple Watch remote.** Big ← / → buttons send arrow keys to the page (for slides), plus previous tab, next tab and reload. FullSurfer needs to be open on the phone.
- **Find in page**, share, downloads, and tabs that are restored on relaunch.

All of these are in the command panel.

## Build and install

You need a Mac with Xcode 27 or later, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`) and an Apple Developer account (a free one works).

1. Create `Local.xcconfig` next to `Config.xcconfig`:

   ```
   DEVELOPMENT_TEAM = YOURTEAMID
   APP_BUNDLE_ID = com.yourname.fullsurfer
   HOME_HOST = example.com
   ```

   `HOME_HOST` is the site the app opens on first launch and for new tabs. Leave it out to use the default, quantana.com.au.

2. Generate the project and open it:

   ```
   xcodegen generate
   open FullSurfer.xcodeproj
   ```

3. On the phone, turn on **Settings > Privacy & Security > Developer Mode** (it restarts, then asks you to confirm).

4. Connect the phone, pick it as the run destination and press Run. With a free account, also trust your developer profile on the phone under **Settings > General > VPN & Device Management**.

### iPhone Duo notes

- Xcode 26 and earlier cannot install onto the Duo, and apps built with the iOS 26 SDK are reported to run as a centred box on the inner display. Use Xcode 27 or later.
- A device added by hand on the Apple Developer website can sit in "Processing" before it can be used for signing. Letting Xcode register it avoids that.

## Layout

- `Sources/FullSurferApp.swift`: app entry and the full-screen layout
- `Sources/BrowserModel.swift`: tabs, navigation, site mode, ad rules, side-tap script, saved state
- `Sources/WebContainer.swift`: hosts the web view and the two-finger gestures
- `Sources/CommandPanel.swift`: the command panel
- `Sources/TabOverview.swift`: the curved tab view

## Credits

- [EasyList and EasyPrivacy](https://easylist.to): ad and tracker lists. CC BY-SA 3.0.
- [DuckDuckGo autoconsent](https://github.com/duckduckgo/autoconsent): declines cookie banners. MPL 2.0.
- [Mozilla Readability](https://github.com/mozilla/readability): reader mode. Apache 2.0.

## License

MIT. See [LICENSE](LICENSE).
