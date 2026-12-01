# AntiSwipe

A small menu-bar app for macOS. Press a shortcut you choose and AntiSwipe closes
the apps you chose, so they are gone before you can swipe to them.

- Lives in the menu bar (no Dock icon).
- Settings window: choose the shortcut, tick the apps to close, and decide whether
  AntiSwipe asks first.
- Everything is saved as you change it, so it is still there next launch.

AntiSwipe is free and open source, under the MIT licence. The source is at
<https://github.com/Myusernameisnotavaliable/AntiSwipe>; pull requests and
issues are welcome.

## Build and run

Only the Command Line Tools are needed; full Xcode is not.

```bash
./build.sh            # makes Build/AntiSwipe.app and the download zip
open Build/AntiSwipe.app
```

The build is universal (Apple silicon and Intel), and `build.sh` also refreshes
`site/downloads/AntiSwipe.zip` so the download page always serves the current app.

The app icon appears in the menu bar. Click it for **Settings…**, or
**Close My Apps Now** to try it without the shortcut.

## The download page

`site/` is a plain static site: `index.html` and `downloads/AntiSwipe.zip`. Open
`site/index.html` in a browser to see it.

It is ready for Cloudflare Pages, which needs no build step:

- **In the Cloudflare dashboard:** Workers & Pages → Create → Pages → Connect to
  Git → pick this repository → Framework preset **None**, build command empty,
  output directory `site` → Save and Deploy. The site is then at
  `https://<project>.pages.dev` and the file at
  `https://<project>.pages.dev/downloads/AntiSwipe.zip`.
- **From Terminal**, with Node installed and `npx wrangler login` done once:
  `npx wrangler pages deploy site --project-name antiswipe`

Run `./build.sh` again before deploying to serve the latest app.

## Input Monitoring

The shortcut has to work while another app is in front, which macOS only allows
with Input Monitoring:

1. In AntiSwipe Settings, click **Ask macOS** (or **Open System Settings**).
2. Turn AntiSwipe on under Privacy & Security → Input Monitoring.
3. If the shortcut still does nothing, quit AntiSwipe from the menu bar and open
   it again: macOS applies the permission when the app starts.

Without the permission the shortcut still works while AntiSwipe's own window is in
front, which is useful to check that the keys are right.

`./build.sh` signs the app ad-hoc so the permission stays with it. Rebuilding
creates a new signature; if macOS then asks again, allow it once more.

## How it behaves

- The shortcut fires once per press: key repeats and a second press within 0.4 s
  are ignored, so apps are never asked to close twice.
- Only apps that are open are closed; the rest of your list is left alone.
- A shortcut needs ⌘, ⌥, ⌃ or ⇧ (or a function key such as F6). A bare letter is
  refused, because otherwise typing that letter anywhere would close your apps.
- With **Ask before closing** on, a short alert lists the apps; cancel closes
  nothing.
- With **Force quit** off, apps with unsaved work show their own save prompt. With
  it on they are force quit and unsaved work is lost.
- macOS keeps some shortcuts for itself (⌘Tab, ⌘Space, and the like), so they never
  reach AntiSwipe; pick another one.
- System apps such as Finder cannot be quit; macOS refuses and the status line in
  Settings says so.

## Files

| File | What it is |
| --- | --- |
| `Sources/AntiSwipe/AntiSwipeController.swift` | Shortcut monitors, the chosen apps, closing them, saving the choices |
| `Sources/AntiSwipe/KeyNames.swift` | Key codes to the names shown in Settings |
| `Sources/AntiSwipe/SettingsView.swift` | The settings window |
| `Sources/AntiSwipe/AppDelegate.swift` | Menu-bar item and the settings window |
| `Sources/AntiSwipe/main.swift` | Starts the app |
| `Resources/Info.plist` | Bundle details, menu-bar only (`LSUIElement`) |
| `build.sh` | Builds `Build/AntiSwipe.app` |
| `site/index.html` | The download page |

## Licence

MIT. See [LICENSE](LICENSE). Copyright (c) 2026 Khizar Ali.
