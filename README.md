# Insta

A personal, calmer Instagram: instagram.com in a WebView, with your own tabs,
Face ID login, and full control over what is hidden.

## Features

- **Tabs & start page**: choose, reorder and enable any of Chat, Following,
  Favorites, Home, Search, Activity, Reels, Profile, and pick which page the
  app opens on. *Following* is Instagram's following-only, chronological feed
  (`/?variant=following`).
- **Face ID login**: log in once by hand and Insta offers to save the login in
  the iOS Keychain / Android Keystore. From then on, Instagram's login form
  gets a *Log in with Face ID* button under *Forgot password?*, and Face ID
  fills the form in and submits it. The tab bar stays hidden until you're
  logged in. Your session cookies are kept by the system
  WebView, so usually you stay logged in and never see the form.
- **Hide & block**: everything is shown by default; nothing is hidden or
  blocked until you turn it on. Toggles for the stories bar, suggested posts, suggested
  accounts, suggested reels, ads in feed and reels, the notes/songs bar,
  Instants, the reels Friends tab, comments, story highlights, and blocking
  Reels / Explore / Stories entirely.
- **Hide something on the page…**: tap anything to hide it. Use Bigger /
  Smaller to choose how much to hide, then save it as one of your own rules.
- **Wellbeing**: a daily time limit with a lock screen, and grayscale mode.
- **Look**: native on each platform via `adaptive_platform_ui`: on iOS 26+
  Apple's own Liquid Glass tab bar, toolbar, buttons, switches and alerts
  (real UIKit views); Cupertino on older iOS; Material 3 on Android. Colours
  follow Instagram (black/white, blue accents). Fonts: Avenir Next on iOS
  (built in), Inter on Android (bundled in `assets/fonts`, SIL OFL).
  Instagram's own tab bar and its "use the app" banners are always hidden;
  Insta's bar shrinks while you scroll down. Pages always fit the screen:
  no zoom, no sideways scrolling (`base.css` + `inject.js` › CORE).

## Project layout

```
assets/inject/
  rules.json   ← all built-in hide/block rules (the file to edit)
  inject.js    ← rule engine, navigation blocking, picker, login fill (no selectors)
  base.css     ← grayscale + picker highlight
lib/
  main.dart
  models/rule.dart             rules.json + custom rules
  models/tab_destination.dart  the pages that can be tabs
  services/settings_store.dart all settings (shared_preferences)
  services/login_vault.dart    secure storage + Face ID
  services/usage_tracker.dart  daily usage time
  screens/browser_screen.dart  WebView, bottom bar, picker, lock screen
  screens/settings_screen.dart settings + tabs editor
```

## Updating the rules

Instagram changes its markup often. When something reappears:

1. **Quick fix, in the app:** Customize › *Hide something on the page…*, then tap
   it. No rebuild needed.
2. **Proper fix, in `assets/inject/rules.json`.** Each rule becomes a toggle
   in Customize (comments below are for explanation only; JSON has none):

```json
{
  "id": "ads_feed",               // unique, never reuse
  "group": "Feed",                // settings section
  "title": "Ads in feed",
  "description": "…",
  "default": true,                // on for new installs
  "onlyOn": "^/reels/",           // optional: regex on the page path
  "hide": [ /* strategies, see below */ ],
  "block": ["^/reels/"]           // optional: regex paths that can't be opened
}
```

A **strategy** finds elements, then picks the element to hide:

| Key | Meaning |
|---|---|
| `css` | CSS selector to find elements |
| `text` | list of short labels (≤40 chars, case-insensitive), e.g. `["Sponsored"]` |
| `scope` | keep only matches inside this selector |
| `exclude` | drop matches inside this selector |
| `target` | what to hide (below) |

| `target` | Hides |
|---|---|
| *(none)* / `"self"` | the match itself (pure CSS, no flicker) |
| `{"closest": "article"}` | nearest ancestor matching the selector |
| `{"up": 2}` | the ancestor N levels up |
| `{"siblingOf": "article"}` | the whole block next to posts (climbs until the parent also holds posts) |
| `"group"` | the smallest element containing all matches (e.g. the stories tray) |
| `"screen"` | the full-screen item (one reel in the viewer) |

**Selector rules:** only use stable things: `href`, `aria-label`, `role`,
`alt`, or visible text. Never use Instagram's generated class names
(`x1lliihq …`); they change with every deploy. Text and `aria-label` depend on
your Instagram language: add translations to the lists if you don't use
English.

**Safety net:** the engine never hides `body`, `main`, `nav` or `section`,
nor any block that contains a feed post (unless the target *is* the post), so
a bad rule can't blank the page.

### Finding selectors

1. Android: enable USB debugging, run the app in debug mode, open
   `chrome://inspect` in desktop Chrome and inspect the WebView.
   iOS: Safari › Settings › Advanced › *Show features for web developers*;
   on the iPhone, Settings › Safari › Advanced › *Web Inspector*; then Safari ›
   Develop › your device. (iOS 16.4+ debug builds are inspectable.)
2. Find the element, look for an `href`, `aria-label` or label text near it,
   and test in the console: `document.querySelectorAll('a[href^="/reels/"]')`.
3. Edit `rules.json` and hot-restart. Rules re-apply live; changed toggles take
   effect without reloading the page.

## Notes & limits

- **Unverified rules:** the reels *Friends* tab, *Instants* and the
  *notes/songs bar* rules are best guesses. Some of these may not exist on
  Instagram's mobile web at all. Use the picker if they show up.
- **Blocking happens in two places:** Flutter's NavigationDelegate (full page
  loads) and `inject.js` (link taps and `history.pushState`, because Instagram is
  a single-page app). `onUrlChange` is a final backstop that sends you back.
- **Two-factor codes** still have to be typed by hand.
- **Uploading photos** from the Android WebView isn't wired up (would need a
  file picker hook).
- Bundle/application id is still `com.example.insta`; change it before
  installing on a real device long-term.
