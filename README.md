# Safari Tab Switcher

Ctrl+Tab for Safari in the order you last used your tabs, with page previews.

![The tab switcher showing recent tabs as a grid of page previews](docs/overlay.png)

Safari's own Ctrl+Tab moves to the next tab in the tab bar. This app takes you back to the tab you were just on. Hold Ctrl to see all your tabs and pick one.

Requires macOS 14 or later, on Apple silicon or Intel.

## Install

1. Download the `.dmg` from the [latest release](../../releases/latest).
2. Open it and drag **Safari Tab Switcher** to **Applications**.
3. Open the app. macOS blocks it the first time; see below.
4. Switch to Safari and click **Allow** when macOS asks whether the app can control Safari.

The app has no Dock icon. It lives in the menu bar and starts at login. You can turn that off in its menu.

### If macOS blocks the app

The app isn't notarized by Apple, so macOS can't check who made it and won't open it at first. To allow it:

1. Try to open the app once, then dismiss the warning.
2. Go to **System Settings → Privacy & Security**.
3. Scroll down and click **Open Anyway** next to Safari Tab Switcher.

Or run this in Terminal after moving the app to Applications:

```sh
xattr -dr com.apple.quarantine "/Applications/Safari Tab Switcher.app"
```

This removes the "downloaded from the internet" mark, so macOS skips its check for this app only. Only do this for a copy you downloaded from this repository. If you'd rather not, [build it yourself](#build-from-source).

## Shortcuts

| Shortcut | Action |
| --- | --- |
| Ctrl+Tab, quick tap | Go back to the last tab |
| Hold Ctrl, press Tab | Move forward through recent tabs |
| Hold Ctrl, press Shift+Tab | Move backward |
| Release Ctrl | Switch to the selected tab |
| Ctrl+W | Close the selected tab |
| Ctrl+R | Reload the selected tab |
| Esc | Cancel |

You can also click a tab. The shortcuts only work while Safari is in front, and Ctrl+W, Ctrl+R, and Esc only while you're switching.

## Permissions

| Permission | Why | Required |
| --- | --- | --- |
| Automation (Safari) | List your tabs, and switch, close, or reload the one you pick | Yes |
| Screen Recording | Show page previews. Only Safari's window is captured | No |

To turn on previews, choose **Enable Page Previews…** from the menu bar icon, then reopen the app.

The app makes no network requests. Tab titles, addresses, and previews stay in memory and are gone when you quit.

## Known limits

- Tabs you visit for less than a second may not count as recent.
- A preview appears once you've visited the tab while the app is running.
- Tabs show the site's first letter instead of its icon.
- With Safari's sidebar open, the sidebar shows up in previews.

## Troubleshooting

**Ctrl+Tab still moves to the next tab.** Check that Safari is turned on under **System Settings → Privacy & Security → Automation → Safari Tab Switcher**, then click Safari's window again.

**It stopped working after an update.** macOS may treat the new version as a different app. Allow it again in the same place.

## Build from source

Needs the Xcode Command Line Tools (`xcode-select --install`).

```sh
./build.sh        # build and install to ~/Applications
./build.sh --dmg  # build a .dmg in build/
```

## License

[MIT](LICENSE)
