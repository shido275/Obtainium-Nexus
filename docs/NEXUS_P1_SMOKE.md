# Obtainium Nexus P1 desktop smoke checklist

Use this checklist to verify the P1 desktop port on real Windows, macOS and Linux machines. Automated build checks compile and package the app, but they do not open the window, load the tray, register the background scheduler or install a downloaded file. Run this checklist on each OS before ticking P1.8 or P0.7 in `PLAN.md`.

## Current status

| OS | Automated build check | Real-OS smoke run |
| --- | --- | --- |
| Windows | Not run yet (`.github/workflows/desktop-checks.yml`) | Not run |
| macOS | Not run yet (`.github/workflows/desktop-checks.yml`) | Not run |
| Linux | Not run yet in CI (local unit tests and Dart bundle only) | Not run |

Update this table and the record below after a run. Keep passing results tied to a commit.

## Builds and test machines

Automated checks: run **Actions → Desktop build checks → Run workflow** (or push to `main` / `freebuff/**`). The workflow runs `flutter analyze`, the translation check and the full unit/widget test suite on Linux, then builds and verifies release bundles on Linux, Windows and macOS. Each job uploads a 14-day artifact for manual testing:

- `desktop-linux-check`: `obtainium-nexus-linux-x64.tar.gz`
- `desktop-windows-check`: `obtainium-nexus-windows-x64.zip`
- `desktop-macos-check`: `obtainium-nexus-macos-<arch>.zip`

Local builds use the same commands:

```bash
# Linux (needs clang, cmake, ninja, pkg-config, libgtk-3-dev, liblzma-dev)
flutter pub get && flutter build linux --release --no-pub

# Windows (Developer Mode enabled)
flutter pub get; flutter build windows --release --no-pub

# macOS (needs Xcode and CocoaPods)
flutter pub get && flutter build macos --release --no-pub
```

Record for each run:

| Field | Value |
| --- | --- |
| Date | |
| Tester | |
| Commit | |
| Build source (CI artifact / local build) | |
| OS version and build number | |
| CPU architecture | |
| Linux only: X11 or Wayland, desktop, tray host (for example AppIndicator extension) | |
| ADB available and Android device connected? | |

## Shared checks (run on Windows, macOS and Linux)

Record each result as **Pass**, **Fail**, **Blocked** or **N/A** in the results table below. A failure needs a note with the log text or screenshot name.

| ID | Check | Steps | Expected |
| --- | --- | --- | --- |
| D1 | Launch and first run | Start the app from the built bundle or artifact. Complete or dismiss the welcome dialogs. | Window opens with the title "Obtainium Nexus". No crash. The apps page is usable. |
| D2 | Desktop layout and shortcuts | Resize the window to 800×600 (it must not shrink smaller). Widen it to 1080 px or more. Press Ctrl/Cmd+N, Ctrl/Cmd+,, Ctrl/Cmd+R and Ctrl/Cmd+F. | Wide layout shows the Apps/Add/Refresh/Settings rail. Each shortcut does its action. Minimum size holds. |
| D3 | Settings platform guards | Open Settings and scroll through every section. Check the App behavior and Background checks sections. | Android-only settings (Shizuku, root, verification apps, Android install modes, Android certificate store, SAF export folder, system font) are hidden. Background interval and "Run background update check now" are visible. "Minimize to tray" is visible on desktop. |
| D4 | Export folder | Check the default export folder in Import/Export. Use the folder picker to choose another folder, then restart. | Default is `Downloads/Obtainium Nexus`. Picked folder persists. Export writes there. |
| D5 | App data and logs persist | Add or import one app (a GitHub release URL is enough). Export apps to JSON and import the file. Restart the app. Check the App logs page and clear logs. | App record and installed/tracked state survive restart. JSON import/export round-trips. Logs exist, are stored on desktop and can be cleared. A non-ASCII app name or file name works. |
| D6 | Source engine and download | Run an update check for the added app. Download its APK/asset. | Check completes with the web engine (no Android-only crash). Download finishes in the app data or export folder. |
| D7 | Background scheduler | Set the background interval to a non-zero value and confirm the OS job with the command in the OS-specific section. Set the interval to 0 and recheck. Set it back to non-zero. Run the app with `--bg-check` from a terminal. | Job is created on non-zero, removed on 0 and created again. The manual `--bg-check` run exits with code 0 and writes a log entry. A scheduler command failure is logged and the app still starts. |
| D8 | Tray icon and menu | Enable "Minimize to tray" in Settings → App behavior. Click and right-click the tray icon. Minimize the window. Restore it, then close the window. Restore it, then choose Quit in the tray menu. | Tray icon appears with localized "Show Obtainium Nexus" and "Quit Obtainium Nexus" menu items. Minimize and close hide the window instead of exiting. Show restores the same window. Quit exits the process and removes the icon. |
| D9 | Tray off | Turn "Minimize to tray" off. Minimize and close the window. | Normal minimize and close behavior returns. The icon is removed. |
| D10 | Tray failure fallback | Test on a desktop where the tray cannot load (Linux without a status-icon host is the easiest case; otherwise record N/A with the reason). Also try enabling the setting there. | The setting stays off or turns itself off. The window still minimizes and closes normally. Enabling the setting shows the "system tray is not available" message instead of hiding the window. |
| D11 | Single instance and deep links | With the app running, start the executable a second time. Then start it with an `obtainiumnexus://` link (or open a link with the OS handler). Repeat while the window is hidden in the tray. | No second window appears. The first window comes to the front. The link is handled by the first instance. A hidden window is shown first. |
| D12 | App webpage | Open an app's detail page and use the webpage control. | Menu wording explains that Windows/Linux have no in-app WebView and opening happens in the system browser. macOS allows the in-app WebView and can open the browser. |
| D13 | Notifications | Allow notifications when prompted. Trigger a test/finished update check or notification path. | No crash on any OS. A notification appears where the OS supports it; unsupported paths fail quietly and log. |
| D14 | Desktop install paths | Try installing a downloaded APK (with and without ADB/device) and try a native installer file (`.exe`/`.msi` on Windows, `.dmg`/`.pkg` on macOS, `.deb`/`.rpm`/AppImage on Linux). Try an archive. | APK opens the ADB device picker when a device is connected, otherwise shows guidance and the containing-folder action. Native files show a confirmation dialog before hand-off. Archives reveal the folder. Nothing installs silently. |

## OS-specific checks

### Windows

| ID | Check | Steps | Expected |
| --- | --- | --- | --- |
| W1 | Scheduler job | After setting a non-zero interval, run `schtasks /Query /TN ObtainiumNexusBgCheck /V /FO LIST`. Set interval to 0 and rerun. | Task exists with a 15-minute schedule and the `--bg-check` argument on non-zero; it is removed at 0. |
| W2 | Tray behavior | Enable "Minimize to tray". Minimize with the title-bar button. Close with the X button. Double-click and right-click the tray icon. | Window disappears from the taskbar when hidden. Double-click or Show restores it. Menu has Show and Quit. Closing does not exit while the tray is active. |
| W3 | Explorer restart | With the tray enabled, restart Windows Explorer from Task Manager (or sign out and back in is not a substitute). | Tray icon reappears after the taskbar returns. If it does not, the window still minimizes and closes normally. |
| W4 | WebView path | Open an app webpage. | System browser opens; the app does not try to load WebView. |
| W5 | Native hand-off | Download an `.exe` or `.msi` file and start its install. Dismiss once, then confirm. | Confirmation appears before the file is handed to Windows. Cancel does nothing. Confirm starts the normal Windows prompt. |
| W6 | Export and data locations | Confirm export files are in `Downloads\Obtainium Nexus` and app data/logs persist after restart. | Files and settings survive restart; no Android storage permission is requested. |
| W7 | Protocol handler | Start `obtainium_nexus.exe "obtainiumnexus://add?url=https://github.com/shido275/Obtainium-Nexus"` while the app is running, including from a hidden tray window. | First instance shows the Add App page; no second process stays open. |
| W8 | Logs | Open the App logs page after several actions. | Entries show; `--bg-check` entries exist after a manual headless run. |

### macOS

| ID | Check | Steps | Expected |
| --- | --- | --- | --- |
| M1 | App launch | Open the artifact (right-click → Open if Gatekeeper warns on the ad-hoc build). | App opens with the Obtainium Nexus icon and title; no signing crash. |
| M2 | Scheduler LaunchAgent | After setting a non-zero interval, run `launchctl print gui/$(id -u)/io.github.shido275.obtainiumnexus.bgcheck` and inspect `~/Library/LaunchAgents/io.github.shido275.obtainiumnexus.bgcheck.plist`. Set interval to 0. | LaunchAgent is loaded with `StartInterval` 900 and `--bg-check`; plist and job are removed at 0. |
| M3 | Tray, close and Dock | Enable "Minimize to tray". Click the yellow minimize button, press Cmd+W, then use the tray menu Show and Quit. Click the Dock icon after hiding. | Minimize and close hide the window; the app stays in the menu bar. Show or Dock click brings the window back. Quit exits. |
| M4 | Tray off | Disable the setting. Close the window and press Cmd+W. | Window closes normally and the app exits per normal macOS behavior. |
| M5 | WebView path | Open an app webpage with the in-app webpage setting on and off. | In-app WebView works; open-in-browser works. |
| M6 | Native hand-off | Download a `.dmg` or `.pkg` and start its install. Dismiss once, then confirm. | Confirmation appears before `open` hand-off. Cancel does nothing. |
| M7 | URL scheme | Run `open "obtainiumnexus://add?url=https://github.com/shido275/Obtainium-Nexus"` with the app running and hidden in the tray. Also test legacy `obtainium://`. | Running app receives the link and shows Add App; hidden window is shown. |
| M8 | Sandbox storage | Add an app, export, restart, and check logs and download folder. | Files are under the allowed app support/Downloads locations; sandbox does not block network, export or logs. |

### Linux

| ID | Check | Steps | Expected |
| --- | --- | --- | --- |
| L1 | Desktop entry | Run `desktop-file-validate linux/data/io.github.shido275.obtainiumnexus.desktop`. Optionally install the `.desktop` file and icon into `~/.local/share/applications` and `~/.local/share/icons/hicolor/256x256/apps`, then update the desktop database. | Validation passes. The app appears in the launcher with the icon and starts with `obtainium_nexus`. |
| L2 | Systemd user timer | After setting a non-zero interval, run `systemctl --user list-timers obtainium-nexus-bgcheck.timer` and read `~/.config/systemd/user/obtainium-nexus-bgcheck.{service,timer}`. Set interval to 0. | Timer is enabled with `OnUnitActiveSec=15min`; service runs the executable with `--bg-check`. Both files and timer are removed at 0. |
| L3 | Tray with host | On a desktop with a status-icon/AppIndicator host, enable "Minimize to tray", minimize, close, restore from the icon menu, then Quit. | Icon appears; minimize and close hide the window. Show restores it. Quit exits and removes the icon. |
| L4 | Tray without host (safe fallback) | On a desktop with no status-icon host (for example GNOME without an AppIndicator extension), enable "Minimize to tray", then minimize and close the window. | Window does not disappear without a way back. Minimize and close keep normal behavior, and no crash occurs. Record the desktop and extension state. |
| L5 | WebView path | Open an app webpage. | System browser opens; the app does not try to use WebView. |
| L6 | Native hand-off | Download a `.deb`, `.rpm` or AppImage. Dismiss once, then confirm. | Confirmation appears before `pkexec`/package-manager or AppImage launch. Cancel does nothing. |
| L7 | URL scheme | With the `.desktop` entry installed, run `xdg-open "obtainiumnexus://add?url=https://github.com/shido275/Obtainium-Nexus"` while running (also hidden in the tray). | First instance shows Add App; hidden window is shown. |
| L8 | Wayland and X11 | Repeat D1, D2, D8 and L4 on the display server in use. Note which display server was tested. | Window, shortcuts, tray fallback and dialogs behave as listed. Record anything that only fails on X11 or Wayland. |

## Results

Fill one line per check for each OS. Use notes for errors, screenshots and log snippets.

| Check | Windows | macOS | Linux | Notes |
| --- | --- | --- | --- | --- |
| D1 Launch | | | | |
| D2 Layout and shortcuts | | | | |
| D3 Settings guards | | | | |
| D4 Export folder | | | | |
| D5 Data and logs persist | | | | |
| D6 Source engine and download | | | | |
| D7 Background scheduler | | | | |
| D8 Tray icon and menu | | | | |
| D9 Tray off | | | | |
| D10 Tray failure fallback | | | | |
| D11 Single instance and links | | | | |
| D12 App webpage | | | | |
| D13 Notifications | | | | |
| D14 Desktop install paths | | | | |
| W1–W8 Windows checks | | N/A | N/A | |
| M1–M8 macOS checks | N/A | | N/A | |
| L1–L8 Linux checks | N/A | N/A | | |

## Sign-off and evidence

- Attach or link screenshots of: first screen, settings with hidden Android section and visible tray switch, tray menu, scheduler query, and the confirmation dialog for a native hand-off.
- Save terminal output for `--bg-check`, scheduler query and `desktop-file-validate`.
- Record the commit hash with every result; a pass against another commit does not count.
- Mark a check **Blocked** when the machine cannot supply the condition (for example no ADB device or no tray host), with the reason.
- After all required checks pass on Windows, macOS and Linux, update the status table here, tick P0.7 and P1.8 in `PLAN.md`, and link the run records in the commit or PR. Until then both stay open.
