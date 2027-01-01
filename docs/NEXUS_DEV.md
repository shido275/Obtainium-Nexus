# Obtainium Nexus Developer Notes

Fork-only notes. Upstream architecture and rules: `docs/DEVELOPER_GUIDE.md`, `docs/CONTRIBUTING.md`, `AGENTS.md`. Feature plan: `PLAN.md`.

## Brand

- Name: **Obtainium Nexus** (short: Nexus).
- Tagline: "Apps from the source, on every screen."
- Colors: violet family. Icon gradient `#9D5CF5` → `#6D28D9` → `#2B0968`. The app theme seed stays `#6438B5` (`obtainiumThemeColor`).
- Font: Montserrat (already bundled at `assets/fonts/Montserrat-Regular.ttf`).
- Logo: the original Obtainium mark (tilted download arrow) is kept. It now sits on a rounded violet tile with a thin ring and an orbit node.

### Visual system

- `lib/theme.dart` builds the shared Material 3 Expressive theme: violet-seeded palette, Montserrat type scale, hairline borders on cards and connected tiles, pill buttons, superellipse search fields, soft FAB shadows and rounded dialogs/sheets. `NexusGradients.orbit` and `NexusGradients.accent` follow the active color scheme; `NexusGradients.brandTile` keeps the fixed icon gradient for the brand mark.
- Wide desktop windows (`>=1080 px`) use a 236 px branded sidebar (`lib/nexus/platform/desktop_navigation_rail.dart`) with the vector `NexusBrandMark`, a gradient active pill and Settings pinned at the bottom. Phone layouts keep the bottom-left **Social feed** FAB in a surface tone and the bottom-right **Add** FAB in the primary color.
- App rows show the icon, name, author, version/date under the author and an update button on the right; dense and TV rows keep the version beside the update action. The app detail header uses a tonal gradient panel. The Social feed page uses a violet gradient hero, a 1080 px content cap on desktop and card-based posts/feeds.

### Brand assets

| File | Purpose |
| --- | --- |
| `assets/graphics/icon.svg` | Master app icon (1024 viewBox) |
| `assets/graphics/icon.png` | 1024 icon (`flutter_launcher_icons` source) |
| `assets/graphics/icon-512x512.png` | 512 store icon |
| `assets/graphics/icon_small.png` | 72 px glyph placeholder used in the app UI |
| `assets/graphics/banner.svg`, `assets/graphics/banner.png` | 1024×500 README and social banner |
| `assets/graphics/badge_obtainium.png` | 646×250 "GET IT ON" badge |
| `android/app/src/main/res/mipmap-*/ic_launcher.png` | Legacy launcher icons (48, 72, 96, 144, 192) |
| `android/app/src/main/res/drawable/ic_launcher_foreground.xml` | Adaptive icon foreground and monochrome layer (white glyph) |
| `android/app/src/main/res/drawable/ic_launcher_background.xml` | Adaptive icon background (violet gradient) |
| `android/app/src/main/res/drawable/ic_notification.png` | 72 px white notification glyph |
| `android/app/src/main/res/drawable-xhdpi/tv_banner.png` | 320×180 Android TV banner |

How to regenerate: render the SVG sources with resvg (`@resvg/resvg-js`) and draw text with `assets/fonts/Montserrat-Regular.ttf`. Launcher sizes: mdpi 48, hdpi 72, xhdpi 96, xxhdpi 144, xxxhdpi 192. Keep the render tools out of the repo.

### Identity (PLAN.md decision 1 answered)

- Android application ID: `io.github.shido275.obtainiumnexus` (normal), `io.github.shido275.obtainiumnexus.fdroid` (F-Droid flavor), `io.github.shido275.obtainiumnexus.debug` (debug). The prefix is the owner's GitHub Pages domain (`shido275.github.io`) written in reverse.
- Dart package name: `obtainium` (imports stay `package:obtainium/...`).
- Android Gradle namespace, Kotlin package and method-channel names: `dev.imranr.obtainium`. These are code identifiers, not install identity. Keeping them keeps upstream merges simple.
- Primary deep link scheme: `obtainiumnexus://` with the actions `add`, `app`/`apps`, `open` and `refresh`. The planned download capture link is `obtainiumnexus://download?url=...`.
- Legacy deep link scheme: `obtainium://` stays in the manifest intent filter. The upstream crowdsourced-config redirector (`apps.obtainium.imranr.dev`) only redirects `obtainium://`, and old links still work. When upstream Obtainium is also installed, Android shows a chooser for `obtainium://` links.
- Picker-less export folder: `Downloads/Obtainium Nexus/`. Exports in the legacy `Downloads/Obtainium/` folder are still listed on TV for import. New exports are never written there.
- Data and export formats: unchanged.
- Signing: Nexus needs its own release key. It cannot update upstream Obtainium, and upstream Obtainium cannot update Nexus.

### Migration from Obtainium

1. In Obtainium, export apps (and settings, if wanted) to a file or the chosen export folder.
2. Install Obtainium Nexus. Both apps can stay installed.
3. In Nexus, import the export file. Tracked apps arrive, plus settings if the export included them. Credentials come across only if the export included them.
4. Optionally remove the imported upstream Obtainium self-tracking entry. Nexus adds itself to the tracked list on first run.
5. Uninstall Obtainium when ready. Its app data is removed with it, so keep the export file.

## Platform shells (P0.4)

Folders: `windows/`, `macos/`, `linux/`, `ios/`. All use the name "Obtainium Nexus" and the ID `io.github.shido275.obtainiumnexus`:

| Target | ID | Notes |
| --- | --- | --- |
| Android | `io.github.shido275.obtainiumnexus` | F-Droid flavor `.fdroid`, debug `.debug` |
| iOS | `io.github.shido275.obtainiumnexus` | Tests use `.RunnerTests` |
| macOS | `io.github.shido275.obtainiumnexus` | App name `Obtainium Nexus.app`; sandbox with `network.client` |
| Windows | `io.github.shido275.obtainiumnexus` | Executable `obtainium_nexus.exe` |
| Linux | `io.github.shido275.obtainiumnexus` | GTK application ID; executable `obtainium_nexus` |

- Icons come from `assets/graphics/icon.png`: iOS AppIcon set (opaque), macOS AppIcon set, Windows `app_icon.ico`, Linux icon and `.desktop` file in `linux/data/`.
- The shells start the shared `lib/main.dart`. P1 platform adapters and desktop/iOS guards are in place; see the P1 sections below for what is verified and what still needs a real OS or device.
- `.github/workflows/release.yml` runs on manual dispatch and has these jobs:
  - `build-android` (ubuntu-latest): APKs (normal and F-Droid flavors, universal and split per ABI) and the normal-flavor AAB (`app-release.aab`), signed with the required Android signing secrets. The job fails before upload when the secrets are missing or when any signature check fails, so it never publishes unsigned APKs.
  - `build-linux` (ubuntu-latest): `packaging/linux/package.sh` builds `obtainium-nexus-linux-x64.tar.gz`, an AppImage, a `.deb`, an `.rpm` and an Arch `.pkg.tar.zst` with the `.desktop` file and icon.
  - `build-windows` (windows-latest): portable `obtainium-nexus-windows-x64.zip`, MSI (`obtainium-nexus-windows-x64.msi`, WiX) and EXE installer (`obtainium-nexus-windows-x64-setup.exe`, Inno Setup). The app executable and the EXE/MSI installers are signed when the Windows signing secrets are set.
  - `build-macos` (macos-26-intel): `obtainium-nexus-macos-<arch>.zip` and `obtainium-nexus-macos-<arch>.dmg` (ad-hoc signed app).
  - `build-ios` (macos-26-intel): unsigned `obtainium-nexus-ios-unsigned.ipa`, or signed `obtainium-nexus-ios.ipa` when the iOS signing secrets are set.
  - `release` (ubuntu-latest): waits for all five builds, downloads the files, creates the `v<version>` tag and a draft release, and attaches `*.apk`, `*.aab`, `*.tar.gz`, `*.deb`, `*.rpm`, `*.pkg.tar.zst`, `*.AppImage`, `*.zip`, `*.msi`, `*.exe`, `*.dmg` and `*.ipa`.
- Android APKs and AAB are signed and verified on every release; the Android signing secrets are required. Windows EXE/MSI and iOS outputs are unsigned unless their optional signing secrets are set (see "Release signing" below); the macOS app is ad-hoc signed only and Linux packages are not signed. MSI and EXE installers trigger Windows SmartScreen warnings until an Authenticode certificate is configured.
- Checked on this Linux machine: `flutter analyze`, `dart format`, and `flutter build bundle --release --target-platform linux-x64` pass. Native builds for Windows, macOS and iOS were not run here.

## Upstream sync (P0.1)

`origin` is the fork (`https://github.com/shido275/Obtainium-Nexus.git`). Upstream is `https://github.com/ImranR98/Obtainium.git`. No second remote was added to this clone; use this fetch path when you need upstream:

- **Automatic sync:** `.github/workflows/upstream-sync.yml` runs on `main` every 6 hours (cron `17 */6 * * *`, UTC), when the workflow file changes on `main`, and on manual `workflow_dispatch`. It fetches upstream `main`, merges with `--no-ff`, keeps the existing `.flutter` pointer, runs `flutter pub get` (and includes a changed `pubspec.lock` in the merge commit), checks that translations are standardized, then runs `flutter analyze --no-pub` and `flutter test --no-pub`. A clean merge that passes these checks is pushed to `main`.
- **Conflicts and failures:** a merge conflict stops with `git merge --abort` and opens (or updates) an issue that starts with `Upstream sync conflict` and lists the conflict files and steps. The run fails once for each new upstream commit; later runs skip that commit while the issue is open. If the merge is clean but a check fails or the push to `main` is rejected, the workflow pushes a branch and opens a pull request titled `Upstream sync needs review` for manual repair.
- **Permissions and limits:** the workflow uses `GITHUB_TOKEN` with `contents: write`, `issues: write` and `pull-requests: write`; no extra secret is needed. Merges pushed with `GITHUB_TOKEN` do not start other push workflows, so the sync workflow runs the checks itself. Scheduled workflows run only from the default branch (`main`). It was not run on GitHub in this workspace; test it with **Actions → Sync upstream Obtainium → Run workflow** after it lands on `main`.

```bash
git remote add upstream https://github.com/ImranR98/Obtainium.git   # once
git fetch upstream --tags
git switch freebuff/6e909553c2e277a31b898317   # or main
git merge --no-ff upstream/main
# resolve conflicts, stage by path, commit, verify
```

- Always merge. Never rebase and never force-push a shared branch.
- Keep Android behavior unchanged unless a Nexus patch needs it. New logic stays in `lib/nexus/` behind adapters.
- Do not move `.flutter` by hand; the sync workflow keeps the existing pointer, and dependency updates handle it separately.
- After a merge run `flutter analyze`, `dart format --set-exit-if-changed .`, the unit tests and the translation shape test.
- Conflict hotspots: `lib/providers/settings_provider.dart`, `lib/main.dart`, `lib/pages/apps.dart`, `lib/pages/home.dart`, `lib/pages/settings.dart`, `lib/providers/apps_provider_import_export.dart`, `lib/app_sources/apkmirror.dart`, `pubspec.yaml` (description only), `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `MainActivity.kt`, `assets/translations/en.json`, `.github/workflows/release.yml`, `docs/DEVELOPER_GUIDE.md`, `README.md`.

## Platform adapters (P0.2, P1.2, P1.3)

Contracts and adapters live in `lib/nexus/platform/`:

| File | Role |
| --- | --- |
| `nexus_platform.dart` | OS detection and capability flags (`isDesktop`, `usesAndroidPackageInventory`, `supportsInAppWebView`, ...). `debugOsOverride` is used by tests. |
| `contracts.dart` | Interfaces: installed-app inventory, installer, notifications, background scheduler, file access, secret store, system integration. |
| `platform_services.dart` | Android adapters call the existing plugins/code (package manager, Workmanager, `NotificationsProvider`, SharedPreferences, SharePlus, url_launcher). Desktop/iOS adapters use `path_provider`, `file_picker`, JSON files for secrets, OS schedulers and system integration. |
| `desktop_background_scheduler.dart` | Windows Task Scheduler, macOS launchd, Linux systemd user timer implementations. |
| `single_instance.dart` | File-lock plus loopback socket single-instance guard; extra launches forward arguments (deep links) to the first window. |
| `lib/nexus/install/adb_contracts.dart` | ADB installer and installed-app inventory behind the platform contracts (P1.9). |
| `lib/nexus/install/desktop_contracts.dart` | Desktop hand-off behind the installer contract (P1.10). |

Core port guards on non-Android:

- Android package inventory (`getAllInstalledInfo`, `getInstalledInfo`, signing info, archive metadata) returns empty/null or is skipped. `reconcileInstallStatus` keeps tracked/imported installed versions when there is no package inventory.
- App data lives under `getApplicationSupportDirectory()` on desktop and iOS; JSON app records and exports stay compatible.
- Exports on desktop and iOS write to `Downloads/Obtainium Nexus/` (desktop) or the app Documents folder `Obtainium Nexus/` exposed in Files (iOS). Desktop lets the user pick another folder with `file_picker`; Android keeps SAF/MediaStore behavior.
- `flutter_fgbg`, `workmanager` and `flutter_local_notifications` are initialized per platform; notifications are a no-op when the OS plugin is unavailable. App logs use a JSON-lines file on Windows/Linux (SQLite on Android/iOS/macOS).
- WebView is used only on Android/iOS/macOS; Windows/Linux open the app page in the system browser. ZIP extraction falls back to pure-Dart `archive` off Android.
- Android-only settings (install modes, Shizuku/root, Android certificate store, signing-certificate verification, verification apps, SAF export folder, system font) are hidden off Android.

## Dependency support (P0.3)

The full audit with resolved plugin targets is in `docs/NEXUS_P0_FINDINGS.md`.

| Dependency | Decision on Windows / macOS / Linux / iOS |
| --- | --- |
| `path_provider`, `shared_preferences`, `url_launcher`, `share_plus`, `app_links`, `file_picker`, `connectivity_plus`, `battery_plus` | keep; guard `getExternalStorageDirectory` and `androidInfo` off Android |
| `flutter_local_notifications` | keep with per-platform initialization; Android icon/actions stay Android-only |
| `dynamic_color`, `permission_handler` | keep where supported; hide Material You on iOS and notification requests off Android |
| `webview_flutter` | keep Android/iOS/macOS; open external browser on Windows/Linux |
| `flutter_archive` | keep Android; pure-Dart `archive` fallback on Windows/Linux |
| `flutter_charset_detector` | keep Android/iOS/macOS; existing UTF-8 fallback covers Windows/Linux |
| `workmanager`, `flutter_fgbg` | keep Android/iOS; OS schedulers on desktop, no foreground stream off Android/iOS |
| `fluttertoast` | Android path kept; desktop logs/toasts through system integration |
| `sqflite` | keep Android/iOS/macOS; desktop log store uses a JSON-lines file for now (`sqflite_common_ffi` remains the future option) |
| `cronet_http` | Android only; `dart:io` fallback elsewhere |
| `android_intent_plus`, `android_package_installer`, `android_package_manager`, `shared_storage`, `android_system_font`, `shizuku_apk_installer` | Android only; guarded or hidden elsewhere, replaced by Nexus adapters |
| `integration_test`, `flutter_test`, `flutter_lints`, `flutter_launcher_icons` | dev/test only; not shipped |

All direct runtime dependencies are open-source and lockfile-resolved. The `fdroid` flavor keeps the `isFdroidBuild`/DCL guards and excludes non-free paths. Recheck licences on every dependency bump.

## Spikes and release inputs (P0.5, P0.6, P0.10)

- **P0.5 APK ↔ AAB converter spike:** ran `aapt2 convert` + `bundletool` (JDK 21, bundletool 1.18.3, build-tools 35, F-Droid 2.0.3 APK) in a throwaway folder. Proto conversion, base module repack, `build-bundle`, signed universal `build-apks`, `apksigner verify` and badging round-trip all passed. Signature files and some resource/manifest bytes differ; details in `docs/NEXUS_P0_FINDINGS.md`. Recommendation: desktop engine with `aapt2` + `bundletool`; no Java runtime on Android/iOS.
- **P0.6 iOS install spike:** primary route is hand-off to SideStore/AltStore/Feather plus share sheet/Files, with an optional local desktop helper later. Every IPA still needs Apple signing; free-account limits and GPL/App Store conflicts are recorded in `docs/NEXUS_P0_FINDINGS.md`. No signing code is built.
- **P0.9 link-scan spike:** plain fetch parses static vendor pages and linked config JS; JS-only/anti-bot pages need a browser or must fail closed. Live VirusTotal calls were not made (no user key).
- **P0.10 signing and release inputs:** Android keystore; Windows Authenticode certificate; Apple Developer Program for Developer ID/notarization and iOS signing; Linux packaging/PGP key. Android release builds require the Android signing secrets; Windows and iOS outputs stay unsigned until their optional secrets are set. Details and owner columns are in `docs/NEXUS_P0_FINDINGS.md`.
- **P0.7 desktop storage smoke test is still open:** no real Windows/macOS/Linux app run was possible without native toolchains and a display. The storage checks are part of `docs/NEXUS_P1_SMOKE.md` (D4, D5, W6, M8).

## Background checks and desktop layout (P1.4, P1.5)

- Android and iOS use Workmanager (15-minute periodic task `obtainiumBgUpdateCheck`; iOS Info.plist declares `fetch` background mode and `BGTaskSchedulerPermittedIdentifiers`).
- Windows registers a Task Scheduler job (`ObtainiumNexusBgCheck`), macOS writes a LaunchAgent plist with `StartInterval` 900, Linux writes and enables a systemd user timer. Each runs the app with `--bg-check`, which performs `bgUpdateCheck` headlessly and exits. All three fall back with a logged warning if the OS scheduler command fails.
- Desktop wide windows (>=1080 px) show a branded sidebar with navigation items (Social feed, Apps, Add, Refresh, Settings). The Social feed item is first and opens the RSS feed page in the main pane; the Settings row for it is hidden while the sidebar is shown. Keyboard shortcuts: Ctrl/Cmd+N add, Ctrl/Cmd+, settings, Ctrl/Cmd+R refresh, Ctrl/Cmd+F focus search. Window title is "Obtainium Nexus"; minimum content size is 800x600 on all desktop runners. Single instance uses a lock file plus loopback socket; extra launches forward deep-link arguments to the running window.
- **Tray icon and minimize-to-tray (P1.5):** a "Minimize to tray" switch on desktop controls the tray icon and hide-on-minimize/close behavior. It is off by default and stored in settings as `minimizeToTray`. `lib/nexus/platform/desktop_tray.dart` is the Dart side behind `NexusPlatform.isDesktop` and uses the method channel `io.github.shido275.obtainiumnexus/desktop_tray` (`setEnabled` with localized Show/Quit labels, `showWindow`). The tray menu offers Show Obtainium Nexus and Quit Obtainium Nexus; single-instance commands and deep links also call `showWindow`.
  - Windows (`windows/runner/flutter_window.cpp`): `Shell_NotifyIconW` with `IDI_APP_ICON`, left click or Show restores the window, close/minimize hides to tray. If `Shell_NotifyIconW(NIM_ADD)` fails, the method returns false and the window closes/minimizes normally. A `TaskbarCreated` message re-adds the icon; if that fails, hiding is disabled.
  - macOS (`macos/Runner/MainFlutterWindow.swift`, `AppDelegate.swift`): `NSStatusItem` with the app icon and menu; `orderOut` hides on close/minimize when the tray is active. A missing icon or button returns false. Dock reopen shows the hidden window.
  - Linux (`linux/runner/my_application.cc`): `GtkStatusIcon` using the bundled `icon.png` (fallback icon name `APPLICATION_ID`) with a popup menu. Close/minimize hides only while the icon is actually embedded in a tray host, so desktops without a status-icon host (for example GNOME without an AppIndicator extension) keep normal window behavior.
  - Failure handling in Dart: missing plugin, platform exceptions and `false` replies leave the tray off, turn the startup setting back off, and show `trayUnavailable` when toggled in Settings. Native code was not compiled or run on real Windows/macOS/Linux machines in this environment; only the Dart channel behavior is unit-tested.

## Desktop install and ADB (P1.9, P1.10)

- `lib/nexus/install/adb_installer.dart` resolves `adb` (explicit path, `ANDROID_HOME`, `ANDROID_SDK_ROOT`, then `PATH`), lists devices, installs/uninstalls APKs, and reads installed apps/versions. It is exposed through `AdbInstallerAdapter` and `AdbInstalledAppInventory`.
- On desktop, an APK install opens a device picker for connected ADB devices and installs on the chosen serial. With no device it shows guidance and an option to open the containing folder. No silent installation.
- Other downloaded native installer files use `lib/nexus/install/desktop_install_handoff.dart`: confirm dialog, then `open`/Explorer/UAC hand-off, Linux AppImage launch, or `pkexec` apt/dnf for `.deb`/`.rpm`. Archives reveal the containing folder instead of running.
- iOS installs are not included in P1 (F2/P5); the iOS shell currently supports checks, downloads and export/import.

## Host package sources (P1.1, P1.2)

- `lib/nexus/packages/host_package_support.dart` is the shared host-aware package layer: extension to `PackageFormat` (`.apk`/`.xapk`/`.apkm`/`.apks`, `.ipa`, `.exe`, `.msi`, `.msix`/`.msixbundle`/`.appx`/`.appxbundle`, `.dmg`, `.pkg`, `.deb`, `.rpm`, `.AppImage`, `.flatpak`/`.flatpakref`), matching packages per OS, Linux `/etc/os-release` `ID`/`ID_LIKE` detection, asset narrowing and format preference.
- GitHub, GitLab/Forgejo, SourceForge, SourceHut, Jenkins, HTML and direct links use `AppSource.isPackageFile`, which keeps Android on APK containers and accepts `.ipa` on iOS or the matching packages on Windows, macOS and Linux. Mixed lists narrow to host-native packages with an APK fallback; an explicit `apkFilterRegEx` still wins. Native GitHub/GitLab/Forgejo assets use `browser_download_url`; APK containers keep the API asset URL and `Accept: application/octet-stream`.
- `SourceProvider.getApp` sets `App.packageFormat` from the selected asset and chooses the default index: Windows `.msi` then `.exe` then MSIX/AppX; macOS `.dmg` then `.pkg`; Linux `.deb` first on Debian-like distros, `.rpm` first on RPM-like distros, otherwise `.AppImage`, then Flatpak; iOS `.ipa`; Android keeps the previous last-index rule. `fetchUpdate`, the add flow and install selection recompute the format for the chosen asset.
- Standalone packages (`.ipa` and desktop formats, not APK containers or archives) download as one file with their extension preserved and go straight to install hand-off (`DesktopInstallHandoff` on desktop, the IPA hand-off sheet on iOS) instead of unzip/tarball extraction. Desktop native downloads are kept after handoff because the OS handler or AppImage may still need them.
- HTML and direct native links skip APK manifest version reading and use the existing pseudo-version fallback. Custom sources accept `exe`, `msi`, `msix`, `dmg`, `pkg`, `deb`, `rpm`, `appimage` and `flatpak` in `assetFilters[].format`. Shared package and version controls in `en.json` use package wording; other locales keep their existing translations until updated.
- Covered by unit tests on Linux (`test/host_package_support_test.dart`, `test/download_file_extension_test.dart`, `test/package_format_test.dart`, custom source definition tests and the existing source, HTML and download tests); real Windows, macOS, Linux and iOS runs are still open.

## iOS shell (P1.6)

- Bundle ID `io.github.shido275.obtainiumnexus`; deployment target, icons and launch screen come from the P0.4 shell.
- `ios/Runner/Info.plist` registers `obtainiumnexus://` and legacy `obtainium://`, enables Files app sharing/in-place opening (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`), declares background `fetch`, and allows HTTP source pages through ATS to match Android cleartext behavior.
- Permission prompts: notifications request alert/sound/badge through `flutter_local_notifications` on iOS. No camera/photo/location permission is requested by current features.
- iOS builds stay unsigned unless the iOS signing secrets are set (see "Release signing (optional)"); no real-device run was possible.

## Desktop build checks and real-OS smoke checklist (P1.8)

- `.github/workflows/desktop-checks.yml` runs automated desktop checks on `workflow_dispatch`, pushes to `main`/`freebuff/**` and matching pull requests. It has three jobs:
  - `linux`: installs the GTK build dependencies, runs `flutter pub get`, translation standardization check, `flutter analyze --no-pub`, the full `flutter test --no-pub` suite, builds `flutter build linux --release --no-pub`, verifies the bundle and desktop entry, packages `obtainium-nexus-linux-x64.tar.gz` and uploads it as `desktop-linux-check` (14 days).
  - `windows`: builds `flutter build windows --release --no-pub`, verifies `obtainium_nexus.exe`, `flutter_windows.dll`, `data/icudtl.dat`, the app icon and translations, packages `obtainium-nexus-windows-x64.zip` and uploads `desktop-windows-check`.
  - `macos`: builds `flutter build macos --release --no-pub`, verifies the app executable, frameworks, bundled icon, bundle ID and URL schemes through `plutil`, packages `obtainium-nexus-macos-<arch>.zip` and uploads `desktop-macos-check`.
- These jobs compile the native runner code on all three OSes (including the tray handlers) and produce artifacts for manual testing, but they do not launch the GUI or verify tray, scheduler, install dialogs or storage behavior. Those checks stay manual.
- `docs/NEXUS_P1_SMOKE.md` is the real-OS checklist for Windows, macOS and Linux: shared P1 checks (layout, shortcuts, settings guards, export folder, persistence/logs, source engine, background scheduler, tray and fallback, single instance/deep links, webpage, notifications, install paths), per-OS scheduler/tray/hand-off checks, a results table, evidence rules and sign-off steps. It also covers the P0.7 storage smoke checks.
- The workflow has not run on GitHub runners yet and no real-OS smoke run has been recorded. Both P0.7 and P1.8 stay open until the checklist passes on all three OSes.

## Sync engine and encrypted file transport (P2)

The sync engine in `lib/nexus/sync/` began as an optional, account-free encrypted file sync: one AES-256-GCM file in a folder you control (for example a cloud-drive or Syncthing folder) or on a WebDAV server you control. The app now exposes one sync entry, **Settings → Cloud sync**, which reuses this engine through the Supabase cloud coordinator. The separate Settings → Encrypted sync row is no longer shown; `SyncSection` in `lib/nexus/sync/sync_page.dart` and `SyncProvider` remain the reusable encrypted-file transport, with sync off by default (`syncEnabled`).

- **Encryption:** `sync_crypto.dart` derives a 256-bit key from the user passphrase with PBKDF2-HMAC-SHA256 (210,000 iterations, random 16-byte salt) and encrypts the JSON document with AES-256-GCM (random 12-byte nonce, authenticated header). The envelope stores only the algorithm names, iteration count, salt, nonce, ciphertext and MAC. The `cryptography` 2.9.0 package (pure Dart) was added for this; no plaintext app data, passphrase or credential is written to the sync file. A wrong passphrase, tampered envelope or changed salt/nonce fails authentication.
- **Storage:** `FolderSyncTransport` stores `obtainium-nexus-sync.obtainium` in the chosen folder and uses the file's SHA-256 as its revision, writing through a temp file. `WebDavSyncTransport` uses HTTP GET/PUT with Basic Auth against a user-supplied file URL; it uses the server's `ETag` as the revision and sends `If-Match` (or `If-None-Match: *` for a new file), treating HTTP 412 as a concurrent-change conflict. If the server sends no ETag, it compares the content hash with a fresh GET before writing. Folder mode is offered on desktop; Android shows WebDAV because folder picking there uses SAF/MediaStore. On iOS the folder picker uses the file picker; WebDAV works on every platform. Use HTTPS where possible. The WebDAV username, URL and folder path are ordinary settings; the WebDAV password is never stored in preferences.
- **Session secrets:** the sync passphrase and WebDAV password are kept only in memory in `SyncProvider` for the current app session. They are cleared when sync is turned off or the process exits. There is no passphrase recovery or passphrase change flow in v1; the same passphrase must be entered on every device, and a wrong passphrase leaves local and remote data unchanged.
- **What syncs:** `sync_payload.dart` extracts only the shared app fields from the existing `App.toJson()` shape: `id`, `url`, `overrideSource`, `preferredApkIndex`, `pinned`, `disabled`, `categories`, `skippedVersion` and `additionalSettings` after sanitising. The app payload keeps upstream-compatible field names and JSON-string `additionalSettings`, so an upstream Obtainium export app can be converted to shared data and merged back (covered by tests). Settings sync only from the portable whitelist `portableSettingKeys` (appearance, categories, list/group/sort options, update-check preferences, update-health preferences, verification preference, export selection preferences); unknown remote setting keys are kept in the document but not applied by this version.
- **What never syncs:** device-local app fields `installedVersion`, `lastUpdateCheck`, `latestVersion`, `apkUrls`, `otherAssetUrls`, `releaseDate`, `changeLog`, `releaseUrl`, `apkSizeBytes`, `latestVersionChangedAt`, `consecutiveFailedChecks`, `isArchived`, `newerReleasesFilteredOut`, `updateHealthDismissedVersion`, plus `author`, `name`, `packageFormat`, `allowIdChange` and `updateHealthEnabled`. Applying a pulled app merges shared fields into the local record and keeps local device fields. Additional settings are stripped of `*-creds`, keys matching API-key/token/password/secret/keystore names, and `skipAuth`; local secret entries are kept locally when shared fields are applied. Device-local settings such as `exportDir`, `installMethod`, Shizuku/root options, background/tray/scheduler switches, sync settings, onboarding flags and any `*-creds` are excluded. Credentials themselves are not synced; the encrypted file protects all synced content.
- **Merge rules:** `sync_engine.dart` is pure and testable. Local sync state (`SyncFileStateStore`, app storage `nexus_sync_state.json`) keeps the last synced base snapshot per record, upstream-style tombstones and unresolved conflicts. Local changes are computed against that base, which acts as the outbox; they stay pending across offline failures. Each record has a logical `revision` and `updatedAt`. Pulls apply only when the local copy is unchanged; pushes bump the record revision by one. When both copies changed differently, the engine writes neither copy, lists the record under Conflicts with local and cloud payloads, and keeps it until the user picks **Keep this device** or **Keep sync file**. No decision uses device clocks. Encrypted file writes require the current transport revision; on a concurrent edit the coordinator retries the read/merge/write up to three times before reporting `syncErrorRetry`. Remote deletions become tombstones and propagate; conflicts between delete and edit are preserved for the user.
- **Legacy file-sync UI:** `SyncSection` keeps the off-by-default enable switch, folder/WebDAV choice, WebDAV fields, passphrase field, **Sync now**, last sync time, pending/conflict counts, last result, conflict cards with local/cloud previews and keep buttons, and per-app status (Synced, Waiting to sync, Conflict, Only on this device). The current **Settings → Cloud sync** page uses the cloud coordinator described below.
- **Verification:** `test/nexus_sync_crypto_test.dart`, `test/nexus_sync_payload_test.dart`, `test/nexus_sync_engine_test.dart`, `test/nexus_sync_transport_test.dart`, `test/nexus_sync_coordinator_test.dart`, `test/nexus_sync_provider_test.dart` and `test/nexus_sync_state_test.dart` cover encryption/authentication, upstream-field compatibility and secret stripping, merge/conflict/tombstone/retry/offline cases, folder and mocked WebDAV transports, wrong passphrase, plaintext-file rejection and provider configuration. No real WebDAV server, real device folder picker or visual UI check has been run in this environment.
- **Related additions after the v1 slice:** the optional Supabase code path is under `lib/nexus/cloud/` and `supabase/` (see "Optional Supabase backend and cloud sync" below); crowdsourced config links are shared through `lib/nexus/community/community_links.dart`; the export/import compatibility test is `test/nexus_export_import_compat_test.dart`. Cloud sync is opt-in and local-first; automatic sync runs while the app is open. Syncing credentials and custom-source records are still not built.

## Custom sources (P3)

Code is under `lib/nexus/sources/`; the page opens from **Settings → Tools → Custom sources**.

- **Definition format:** versioned JSON (`schemaVersion` 1) with `id`, `name`, `author`, `version`, allowed `hosts`, `allowPrivateHosts`, ordered request steps (method, URL template, headers, body), named variables, extractors (JSON path, regex with optional capture group, CSS selector), version rule, asset extraction/filters (name regex, architecture, format) and notes. Invalid or unknown fields fail with a path-qualified message (`custom_source_json.dart`, `custom_source_definition.dart`, `custom_source_extractors.dart`).
- **Runtime:** `CustomSource` implements `AppSource` from a definition and `CustomSourceRegistry` holds enabled definitions. `SourceProvider` checks override custom-source IDs, then override AltStore IDs, then built-in source matching, AltStore hosts, custom-source hosts and hostless built-ins (HTML last). `lib/main.dart` loads enabled definitions at startup. Built-in sources are unchanged.
- **Store:** `custom_sources.json` in the app data folder holds definitions with enabled, created and updated times (`custom_source_store.dart`); `CustomSourceStore.memory()` is an in-memory store for widget tests. `syncCustomSources` controls the optional export/sync inclusion. Clone, enable/disable and delete with confirmation are on the page.
- **Editor and tester:** raw JSON editor with a working template (`custom_source_templates.dart`), Validate and Save, and a Test dialog (`custom_source_tester.dart`) that runs a sample URL through the definition and shows name, version, asset URLs and errors without installing. There is no separate per-field form editor.
- **Safety:** per-source host allow-list; localhost, loopback and private network hosts are blocked unless the definition sets `allowPrivateHosts`; request timeouts, response size caps and redirect limits; no shell or script execution. The page shows warnings before enabling private-host sources and when testing. Script sources (P3.6) are not built.
- **Import/export and links:** `obtainiumnexus://custom-source?...` deep links import a definition from the URL/query payload in `lib/pages/home.dart` (`customSourceImported` notice). Exports include an optional `customSources` field only when inclusion is on (`CustomSourceRegistry.includeInExports`, wired in `apps_provider_import_export.dart`); upstream Obtainium ignores the extra field. The account-free sync file keeps definitions in the encrypted document; the optional Supabase schema has a `source_records` table.
- **Tests:** `test/nexus_custom_source*_test.dart` (77 tests) cover the definition, extractors, templates, safety, store, registry, source, tester and page.

## APK ↔ AAB converter (P4)

Code is under `lib/nexus/convert/`; the page opens from **Settings → Tools → Convert**.

- **Engines:** `ConversionEngine` exposes `aabToApk` and `apkToAab` with progress and warnings. `BundletoolConversionEngine` locates `java`, `aapt2` and `bundletool` (explicit path, environment, then `PATH`) and runs them through an injectable process runner. AAB → APK supports universal or split output and signing with the chosen key. No Java runtime is bundled; the P0.5 spike used system JDK 21 and bundletool 1.18.3.
- **APK → AAB:** pure-Dart best-effort builder (`apk_to_aab.dart`, `zip_bundle.dart`) creates a single base module with proto manifest/resources and `BundleConfig.pb`, and reports lost parts (signatures, split modules, unknown files). Output is for local use, not Play Console upload.
- **Keystores:** `keystore_service.dart` imports or generates a key store, remembers the alias in preferences, and keeps keys in app data. Keys are never logged, exported or synced. The UI explains that updates need the same signing key.
- **Routing and UI:** `ConversionRoutePlanner` sends converted APKs to the Android installer, the ADB installer on desktop, or save/share; AAB always saves/shares. The page has file pick, direction, options, progress, save/share and lossy/unverifiable warnings, plus the ownership notice.
- **Tests:** `test/nexus_convert*_test.dart` (56 tests) cover ZIP bundles, the APK→AAB builder with generated fixtures, keystores, engine and routing with fake process runners. Host validation on Linux with JDK 17, aapt2 and bundletool 1.18.3 passed for AAB → universal APK (checked with `aapt2 dump packagename`) and APK → AAB (`build-bundle` and `validate`). Installing a converted APK on an emulator or device was not possible here.

## AAB Installer

Code is under `lib/nexus/aab/`; the page opens from **Settings → Tools → AAB Installer** on Android and desktop (hidden on iOS).

- **Pure-Dart AAB engine:** `aab_converter.dart` reads a `.aab` bundle and builds signed split APKs for the current device without Java or bundletool. It follows the conversion rules of the GPL-3.0 XFiles AAB installer by the Local1st XFiles contributors, ported to Dart: proto XML and resource table to binary Android formats, `BundleConfig.pb` optimizations and splits, targeting by ABI, SDK, language and texture format, and an APK v2 signature with a self-signed RSA key (`aab_signing.dart`). Android API 26+ accepts the v2-only signature; there is no v1 JAR signature.
- **Signing key:** the first run creates a 2048-bit RSA key and certificate (`aab-signer.json`) in app data. Later runs reuse it. The key never leaves the device. Updates need the same key, so the UI warns that a new key needs the old app uninstalled first.
- **Android flow:** `aab_install_service.dart` probes the device SDK, ABIs and system features, runs inspection and conversion in isolates, writes APKs under the cache folder, and calls the configured installer (Stock, Shizuku or Root; External falls back to the Stock installer so all splits share one session). The page shows bundle details, modules, progress, results, retry and share. Errors map to localized `aabError*` strings. No ads and no network calls.
- **Desktop flow:** the page inspects with the pure-Dart engine, converts a universal APK with `DesktopConversionEngine` (Java, bundletool, keytool; same missing-tool hints as the Convert page), then hands the APK to ADB install or share.
- **Tests:** `test/nexus_aab_converter_test.dart` covers the engine, signing, signatures, XML and resource output, error codes and the install service through isolates. `test/nexus_aab_installer_page_test.dart` covers the page on Android, iOS and desktop with fakes. Host checks with real tools on Jellyfin and Zulip AABs passed (`apksigner` v2 verify, `zipalign -c 4`, `aapt2 dump` parse and XML/resource compare against bundletool output). Installing on a real Android device was not run here.

## IPA sideloading (P5)

Code is under `lib/nexus/ipa/`. IPA package format support from P1 is used throughout; installation is always a hand-off.

- **Sources:** GitHub, GitLab, HTML and direct-link sources pick `.ipa` files when the package format or asset name matches. `AltStoreSource` (`altstore_source.dart`) parses AltStore/SideStore repository indexes (versions, minimum iOS, sizes, icons) as an `AppSource`. `AltStoreRegistry` stores user-added repository URLs in SharedPreferences (`altStoreSources`), and `SourceProvider` matches AltStore identifiers and host URLs. The Add App page has an **AltStore sources** chip and dialog to add or remove repositories.
- **Version reading:** `ipa_version_service.dart` reads `Payload/*.app/Info.plist` from a local IPA using `plist.dart` (XML and binary plists), reports version/build and filters by minimum iOS version.
- **Hand-off:** `ipa_handoff.dart` and `ipa_ui.dart` provide the hand-off sheet: save IPA, share, open in SideStore/AltStore/Feather when a scheme is available, copy path, and manual installed-version marking. `lib/pages/app.dart` routes IPA installs to the sheet and adds a secondary hand-off icon. The sheet explains signing, 7-day expiry and free-account limits.
- **Desktop helper:** `ipa_desktop_helper.dart` lists connected iOS devices over USB/Wi-Fi, reads installed app plists, signs with `zsign` using a user-provided certificate, provisioning profile and password (memory only), and installs with `ideviceinstaller` after separate consent. No Apple ID account sign-in is built and no password is stored. `ipa_refresh_service.dart` records installs (UDID, bundle ID, IPA path, installed time, certificate/profile paths, never the password) in `nexus_ipa_refresh.json`; the helper sheet lists apps due under the 7-day/24-hour refresh policy and offers a consent-gated **Refresh due apps** action while the sheet is open. Refresh is manual while the sheet runs, not a background daemon.
- **TrollStore:** `SchemeTrollStoreDetector` checks the `apple-magnifier://` URL scheme on iOS; the hand-off sheet offers **Install with TrollStore** only when present.
- **Tests:** `test/nexus_ipa*_test.dart` (core and UI, including desktop helper, refresh service and hand-off tests) and `test/nexus_altstore_registry_test.dart` cover models, plists, AltStore parsing, version service, hand-off planning, signing/install commands, refresh tracking and UI with local fixtures and fake runners. No iPhone, real signing tool or real install was available.

## Download manager (P6 Part A)

Code is under `lib/nexus/downloads/`; the page opens from **Settings → Tools → Downloads**.

- **Engine:** `DownloadEngine` is pure Dart. It has a persistent queue with priority and a concurrency limit, HTTP Range probe with single-stream fallback, segmented multi-connection downloads when supported, preallocation, pause/resume and resume after restart using partial files, retry/backoff, redirects, custom headers, proxy support, a global speed limit, SHA-256 verification when a hash is given, and file-name conflict handling. The schedule model supports a start time or an off-peak window; clipboard watch and `obtainiumnexus://download?url=...` link capture are in `link_capture.dart`.
- **Store:** `download_store.dart` writes the queue and resume metadata as atomic JSON app data, with a memory store for tests. The plan's SQLite store is not implemented; this is an optional store swap.
- **UI:** `downloads_page.dart`, `downloads_ui_controller.dart` and `downloads_ui_settings.dart` provide active/all/done filters, per-task status, progress and details, pause/resume/cancel/retry/remove actions, open containing folder, add-link and batch URL dialogs, clipboard watch, and settings for proxy, speed limit, concurrency (1–8), connections per file (1–16) and schedule. On desktop, a **Start Obtainium Nexus at login** toggle calls `DesktopAutoStart.sync` when settings are saved and registers Windows HKCU Run, a macOS LaunchAgent, or a Linux XDG autostart entry (`desktop_auto_start.dart`); moving the executable needs the toggle saved again. The silent-mode value is stored in settings but not yet connected to download notifications. Tray menu entries are not added; the existing app tray icon has only Show/Quit. Tracked-app downloads still use the upstream downloader rather than this engine.
- **Tests:** `test/nexus_downloads_*_test.dart` cover models, the engine (including a local HTTP server for Range, resume, segmented transfers, retries and checksums), schedule, link capture, stores, controller and the page. `test/nexus_desktop_auto_start_test.dart` covers auto-start command/file generation, errors and the settings toggle with fake runners and temp homes. No real Windows/macOS/Linux download or login check was possible here.

## System apps (P6 Part B)

Code is under `lib/nexus/app_manager/`; the page opens from **Settings → Tools → System apps** on Windows and macOS. It is separate from Obtainium's tracked apps; the Tracked tab can link a tracked app to an installed host-OS copy for version comparison and unlink it. Links persist in `nexus_app_manager_links.json` (`TrackedAppLinkService` and `DesktopAppLink` in `system_app.dart`) and show equal, system-newer, tracked-newer or unknown states.

- **Windows:** `windows_inventory.dart` reads uninstall entries (HKLM/HKCU, 32/64-bit), MSIX/Store apps and winget data through an injectable process runner (`powershell`). `windows_actions.dart` builds consent-gated launch, uninstall (official uninstaller or winget), update checks, install from downloaded installer or winget ID, batch update and portable-folder tracking actions. No elevation is requested by the commands.
- **macOS:** `macos_inventory.dart` scans `/Applications`, `~/Applications`, Homebrew casks/formulae and readable App Store apps through an injectable runner and file system. `macos_actions.dart` builds launch, move-to-Trash uninstall with leftover listing and user confirmation, Homebrew/Mac App Store updates, `.dmg`/`.pkg`/`.zip` installs and quarantine handling.
- **Shared:** `system_app.dart`, `system_apps_service.dart`, `app_manager_common.dart` and `system_apps_ui.dart` give search, sort, details and action buttons. Commands are PowerShell/Homebrew/`osascript`/`plutil` calls, not compiled C#/Swift helper binaries.
- **Tests:** `test/nexus_app_manager_common_test.dart`, `nexus_app_manager_windows_test.dart` and `nexus_app_manager_macos_test.dart` (57 tests) use fake process runners and temporary folders. No real Windows or macOS inventory, launch, uninstall, install or update was run.

## Link finder and safety scan (P7)

Code is under `lib/nexus/safety/`; the page opens from **Settings → Tools → Link finder**.

- **Site checks (`site_scanner.dart`):** HTTPS/certificate and redirect-chain inspection (`connection_security.dart`), `robots.txt` handling (`robots.dart`), domain age through RDAP (`rdap_client.dart`), page signs such as popups, redirect ads, off-domain download links, fake warnings, auto-download and hidden frames (`page_signs.dart`), all through a bounded page fetcher with timeouts and size limits. The optional Google Safe Browsing v4 Lookup feed (`safe_browsing_feed.dart`) runs only when the user enters an API key; it sends the final page URL to Google, keeps the key in memory only, and fails closed on feed errors. Script-only pages stop with a clear message; no headless browser is used, and logins, captchas and paywalls are never bypassed.
- **Installer finder:** `installer_finder.dart` crawls the pasted page and same-site links within depth, page-count, size and time limits, reuses the custom-source extraction logic, and classifies candidates by OS, architecture and version (`installer_classifier.dart`): Windows `.exe`/`.msi`, macOS `.dmg`/`.pkg`, Linux `.AppImage`/`.deb`/`.rpm`/Flatpak, Android `.apk`, iOS `.ipa`.
- **Quarantine and scanning:** downloads go to a quarantine folder first (`quarantine.dart`). SHA-256 is always computed. `virus_total_client.dart` with `virus_total_rate_limiter.dart` queries VirusTotal v3 by hash first (500/day, 4/minute honored); the API key is user-supplied and stored in app-local storage, never shipped. Unknown hashes stay blocked unless the user consents to upload, because uploaded files are shared with vendors. The page states what leaves the device and that a clean result is not proof of safety.
- **Isolated checks and signatures:** `isolated_check.dart` plans/configures methods with fake-runner tests (Windows Sandbox `.wsb` with networking/clipboard off, Linux VM preferred over a container, macOS VM, or block); `cloud_sandbox.dart` is an interface and request builder only, with no provider wired. `signature_inspector.dart` reads available signature metadata (Authenticode, Developer ID/notarization, package/APK/IPA signals) without OS trust-store validation.
- **Blocklist updates:** `blocklist.dart` stores manual entries; the Link finder page also accepts an HTTPS blocklist URL (`remote_blocklist.dart`). Fetching reads JSON entries or one URL per line (1 MiB body cap, 5000-entry cap, HTTPS-only redirects), merges new URLs without deleting local entries, and remembers the last URL for prefill. Updates are manual, not scheduled. Mock-server tests cover parsing, limits, merging and the page action; no live blocklist source is shipped.
- **Verdict and release:** `verdict.dart` and `safety_scan_service.dart` fail closed: only a pass can move a file out of quarantine, and only on an explicit release action. Unknown results warn; hard blocks (including the local blocklist in `blocklist.dart`) cannot be overridden. Nothing is ever auto-installed or auto-run. Released files go through the existing P1.9/P1.10/P5 install hand-offs or save/share; install actions stay with the normal consent flows.
- **UI:** `link_finder_page.dart`, `link_finder_ui_controller.dart` and `link_finder_ui_report.dart` provide the link box, host-OS default with another-OS picker, progress, the site/file/VT/isolated report, verdict, quarantine actions and report/consent dialogs.
- **Tests:** `test/nexus_safety_*_test.dart` (89 tests) and `test/nexus_link_finder_page_test.dart` (5 tests) cover site-scanner fixtures (good, popup, redirect-ad and script-only pages), classification, verdict rules, the VirusTotal client against a fake server (rate limits, unknown file, errors, upload consent), quarantine moves/deletes, release rules and the page. Live VirusTotal and vendor-page calls, real OS downloads/quarantine and launching a real sandbox were not possible here.

## Optional Supabase backend and cloud sync (P2 optional)

The app has a single **Settings → Cloud sync** entry. It combines the optional Supabase account, local-first app/settings sync and community catalog; the separate Encrypted sync and Cloud account rows were merged. Normal local use needs no account. The backend code path is pure HTTP (`package:http`), with no Supabase SDK dependency.

- **Configuration:** `supabase_config.dart` accepts a project URL (HTTPS, or HTTP only for localhost) and the Supabase **anon** key from settings or Dart defines `NEXUS_SUPABASE_URL` and `NEXUS_SUPABASE_ANON_KEY`. Keys starting with `sb_secret_` or JWT service-role keys are rejected with `cloudAnonKeyServiceRole`; the service role key must never be shipped. Settings are saved locally in app data via `cloud_http.dart`/`cloud_account_service.dart`.
- **Auth:** `supabase_auth_client.dart` implements email one-time code and magic-link sign-in, code/token-hash verification, callback parsing, session refresh, sign-out of all devices, user lookup and account deletion through the `delete-account` Edge Function (called with the bearer token; the function derives the user from the verified JWT, never from the body). Sessions live in a JSON file under app storage via `cloud_session_store.dart`, not shared preferences. `CloudAccountService.eraseCloudData()` calls the `nexus_erase_data` RPC to clear the cloud copy while keeping the account and local data. No OAuth provider is implemented.
- **Sync client and coordinator:** `cloud_sync_client.dart` pushes and pulls records with expected-revision checks (conflict on mismatch), parses server revisions/changed sequence, upserts devices, reads/saves the sync cursor, converts cloud records to the existing sync record models, and calls erase/delete endpoints. `cloud_sync_coordinator.dart` pulls all pages from cursor zero, runs `SyncEngine.plan`, pushes local changes with the base revision, turns server revision mismatches into conflict cards (keep local or keep cloud), applies cloud changes locally, propagates tombstones, and saves state in `nexus_cloud_sync_state.json` with the owner user ID. It reuses the merge, secret-stripping and shared-field rules described in the sync-engine section.
- **Auto sync and account guard:** `cloud_sync_provider.dart` owns the signed-in session and runs one full sync after restore or sign-in, a 1.4 s debounced sync after local app/settings edits while the app is open, and a 45 s poll. It exposes status (syncing, synced, error, offline), last sync, conflicts, pending count, **Sync now**, sign-out, **Erase my cloud copy** (two-step confirm, clears cloud records and resets sync state while local data stays), account delete, and an account-mismatch guard with keep-this-device or use-account-library choices. Sync state is not shared with the encrypted file transport.
- **Migrations:** `supabase/migrations/20261226000000_nexus_cloud_sync.sql` creates `devices`, `app_records`, `setting_records`, `source_records`, `sync_state`, revision/time/change-sequence triggers, owner-only RLS policies, and RPCs for guarded push/pull and monotonic cursors. `20261226000100_nexus_community_catalog.sql` adds the read-only `community_configs` catalog, `community_config_reports`, report ownership and moderation policies. `20261227000000_nexus_erase_cloud_data.sql` adds `nexus_erase_data()`, scoped to `auth.uid()`, to delete the caller's synced records, devices and cursor rows without deleting the account. `supabase/functions/delete-account/index.ts` is the Deno Edge Function for account deletion.
- **Cloud sync page:** `cloud_account_page.dart` handles config, sign-in/verify/callback, signed-in FlowState-style controls (identity, status text, **Sync now**, **Sign out**, two-step **Erase my cloud copy**, account delete), conflict cards, the account-mismatch warning, and a read-only community catalog with search, refresh, copy URL and a report dialog. `cloud_account_ui_helpers.dart` holds helpers. The anonymous catalog requires configuration; reporting requires sign-in.
- **Tests and limits:** `test/nexus_cloud_*_test.dart` cover config validation, HTTP error mapping, auth/session storage, sync client, fake-server coordinator merge/conflict/tombstone tests, provider auto-sync/erase/account-mismatch tests, the FlowState-style page, community catalog, and migration/Edge Function source checks. No Supabase project was created here and no migration, RLS policy, Edge Function or live call was run against a real backend; treat this code path as untested in production. Automatic sync runs only while the app process is open (no OS background task).

## Social feed (RSS)

Code is under `lib/nexus/social/`; the page opens from the first item of the desktop navigation rail (Social feed, above Apps) on wide desktop windows. On layouts without the rail, the apps view has a **Social feed** floating button at the bottom left, opposite the **Add** button at the bottom right. The feed page then shows a back arrow that returns to Apps, and Android back also exits the feed. The page stays available from **Settings → Tools → Social feed** (`social_feed_page.dart`).

- **Default feeds:** `defaultSocialFeedSources()` contains the GitHub Obtainium releases feed (`https://github.com/ImranR98/Obtainium/releases.atom`) and the GitLab tags feed (`https://gitlab.com/gitlab-org/gitlab/-/tags?format=atom`). They are used only when no store file exists yet. Removing both feeds saves an empty list, and **Restore default feeds** adds back any missing default without duplicating a feed that already has the same URL.
- **Parsing and fetching:** `social_feed_parser.dart` parses Atom, RSS 2.0 and RDF feeds with the existing `xml` package. It handles CDATA, namespaced fields (`dc:creator`, `dc:date`, `content:encoded`), Atom alternate links, relative links resolved against the feed URL, HTML-stripped plain-text summaries, authors, and ISO, HTTP and RFC 822 dates (numeric offsets and common named zones). `social_feed_service.dart` fetches over HTTP/HTTPS only with a 20-second timeout, up to 5 redirects, a 2 MiB body cap, 30 entries per feed and a descriptive user agent. Feed URLs with credentials, whitespace or non-HTTP schemes are rejected.
- **Cache and merge:** `SocialFeedStore` writes `nexus_social_feeds.json` under app storage with an atomic temp-file rename. Feeds, cached entries and the last update time survive restart. On refresh, each feed is fetched independently: a failure keeps that feed's cached entries and shows an error line, while other feeds still update. `lastUpdated` changes only when at least one feed succeeds. A corrupt store file falls back to the default feeds. Limits are 50 feeds, 200 combined entries, 160-character feed titles, 300-character entry titles, 600-character summaries and 120-character author names, with safe rune truncation.
- **Page:** shows the feed list, latest posts sorted newest first with undated posts last, per-feed error banner, last update time, refresh button and pull-to-refresh, add-feed dialog, remove confirmation, restore-defaults button, and open/copy actions for each post. Add checks the URL and fetches the feed before saving; the feed's title is used unless the user enters a name, with the host as fallback. Posts open in the external browser; summaries are plain text and no HTML or scripts are rendered. Nothing installs automatically. On layouts without the rail, the Settings row pushes the page as a direct `MaterialPageRoute` (full-page tools cannot be nested inside `_pushPage`'s scroll adapter); the other Settings → Tools rows use the same direct route helper. On wide desktop windows the home rail shows the page as a tab and keeps its state while switching to Apps.
- **Tests:** `test/nexus_social_feed_test.dart` (30 tests) and `test/nexus_social_feed_page_test.dart` (6 tests) cover Atom/RSS/RDF parsing, dates, HTML cleanup, truncation, URL validation, encodings, timeouts, network/HTTP/size/format errors, store persistence and corrupt files, cached offline entries, failure isolation, add/duplicate/remove/restore flows, direct-route opening and back navigation, opening links and errors. Both default URLs were fetched and parsed on 2026-12-27 (10 GitHub entries and 20 GitLab entries). No real-device or visual UI check was run. Refresh is manual only; there is no background feed sync.

## Status and what is still open

- P0–P7 implementation is in place with unit and widget tests (P1 core port, account-free sync, custom sources, social feed, converter, IPA hand-off and desktop helper, download manager with desktop auto-start, Windows/macOS system apps with tracked-app links, link finder with optional Safe Browsing and remote blocklist updates, and the optional Supabase code path). Settings → Tools hosts the new pages.
- **Verified on this Linux machine:** `flutter analyze --no-pub` is clean, changed/new files are formatted, `node assets/translations/standardize.mjs` reports every locale at the same 1806-key set, focused tests pass, the two default social feed URLs were fetched and parsed, and host conversion checks with JDK 17, aapt2 and bundletool 1.18.3 pass.
- **Not verified here (no hardware, accounts or live services):** Android builds/install on a device or emulator; Windows, macOS, Linux GUI and iOS builds or smoke tests; native tray code and the desktop CI workflow; real IPA downloads, signing or device hand-off; real Windows/macOS system-app inventory and actions; real login auto-start behavior; live WebDAV or folder-picker runs; a live Supabase project (migrations, RLS, auth, Edge Function, community catalog); live VirusTotal, Google Safe Browsing, vendor-site, remote blocklist or cloud-sandbox calls; launching a sandbox VM/Windows Sandbox; a real-device or visual check of the social feed page. Each phase item above marks its own open checks.
- **Known gaps:** the download queue uses JSON rather than SQLite (P6.3); the download engine is not yet used for Nexus tracked-app downloads; download notifications and silent mode are not wired; no tray menu entries for downloads; no script sources (P3.6); no bundled Java runtime; no Apple ID account sign-in; no background IPA refresh daemon; no cloud sandbox provider or browser extension; no OAuth; cloud sync runs only while the app is open (no OS background sync); the social feed refreshes only on open, pull-to-refresh or the refresh button and has no background updates.


## Release signing

`.github/workflows/release.yml` requires the Android signing secrets: the `build-android` job fails and names the missing secrets when any are absent. Windows and iOS outputs are signed when their matching GitHub repository secrets exist; without them those jobs still build unsigned outputs. Add secrets under **Settings → Secrets and variables → Actions → Repository secrets**. If only some secrets for a platform are set, that job fails and names the missing ones. macOS stays ad-hoc signed and Linux packages stay unsigned.

| Target | Required secrets | Optional secret | What gets signed |
| --- | --- | --- | --- |
| Android APKs and AAB (required) | `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD` | — | All eight release APKs (normal and F-Droid, universal and per-ABI) and the normal AAB (`app-release.aab`) |
| Windows EXE and MSI | `WINDOWS_CERTIFICATE_BASE64`, `WINDOWS_CERTIFICATE_PASSWORD` | `WINDOWS_TIMESTAMP_URL` (default `http://timestamp.digicert.com`) | `obtainium_nexus.exe` (also inside the portable ZIP and installers), `obtainium-nexus-windows-x64-setup.exe` and `obtainium-nexus-windows-x64.msi` |
| iOS IPA | `IOS_CERTIFICATE_P12_BASE64`, `IOS_CERTIFICATE_PASSWORD`, `IOS_PROVISIONING_PROFILE_BASE64` | `IOS_EXPORT_METHOD` (default `ad-hoc`; Xcode also accepts `development`, `app-store` or `enterprise`) | `obtainium-nexus-ios.ipa` (the unsigned build stays `obtainium-nexus-ios-unsigned.ipa`) |

Secret values and workflow behavior:

- `ANDROID_KEYSTORE_BASE64`: one-line base64 of the release keystore (JKS or PKCS12). `ANDROID_KEY_ALIAS` is the key alias inside it. The workflow writes a temporary `android/key.properties` and keystore file, lets Gradle sign the APKs and AAB, checks all eight APKs with `apksigner` and the AAB with `jarsigner` before upload, then deletes both files. Missing Android secrets fail the job instead of publishing unsigned APKs.
- `WINDOWS_CERTIFICATE_BASE64`: one-line base64 of the Authenticode PFX/PKCS12 certificate with its private key. `WINDOWS_CERTIFICATE_PASSWORD` is its password. The workflow signs with the newest x64 `signtool.exe` from the Windows SDK and requires `Get-AuthenticodeSignature` to report `Valid`, so use a certificate from a trusted CA. `WINDOWS_TIMESTAMP_URL` overrides the default RFC 3161 timestamp server. The PFX file is deleted in a cleanup step.
- `IOS_CERTIFICATE_P12_BASE64`: one-line base64 of the Apple signing certificate `.p12` with its private key. `IOS_CERTIFICATE_PASSWORD` is its password. `IOS_PROVISIONING_PROFILE_BASE64` is one-line base64 of the `.mobileprovision` file for bundle ID `io.github.shido275.obtainiumnexus`; its team ID, UUID and name are read from the profile. The certificate must match the profile's allowed certificates, and the `.p12` should hold only that signing identity. The workflow installs the certificate in a temporary keychain and installs the profile, runs `flutter build ipa` with manual signing and a generated `ExportOptions.plist`, checks the embedded profile and runs `codesign --verify --deep --strict`, then removes the keychain, profile and temporary files.
- Base64 values must be one line. On Linux use `base64 -w0 <file>`; on macOS use `base64 -i <file> | tr -d '\n'`.

The secrets are passed only to the steps that need them. Signing files live in `$RUNNER_TEMP` or are removed in `if: always()` cleanup steps. Never commit keystores, certificates, profiles or `android/key.properties`. After the first signed release, add the signing certificate fingerprints to `README.md`.

## Self-update version matching

- Nexus release tags use `v<base>-nexus.<build>` (for example `v1.7.6-nexus.6`). `lib/nexus/release/nexus_release_version.dart` parses the base version and Nexus build number, and compares the build number when both the installed version and the release tag are Nexus versions of the same base. This applies only to the self-tracking app IDs (`io.github.shido275.obtainiumnexus`, `.fdroid` and `.debug`). Version detection, version reconciliation and the update-badge decision use this match.
- The `build-android` job passes the Nexus release tag without the leading `v` as Flutter's `--build-name`, so Android reports `1.7.6-nexus.6` as the installed `versionName`. Reconciliation adopts this on-device value, so later releases compare their build numbers and the badge clears after an install.
- An install built before this version-name stamping reports only the base version (`1.7.6`). When the tracked version is a Nexus tag, reconciliation keeps that tag so a newer Nexus build still shows as an update. When the tracked version is only the base version, it cannot identify the installed Nexus build and the next Nexus release is adopted as current once.
- A real base version change (for example installed `1.7.6-nexus.6` and remote `v1.7.7-nexus.1`) follows the normal update rules.

## Release trigger: "giv it"

When the user says exactly **"giv it"** (and only then), run this checklist:

1. Review `git status` and the diff. Run the needed checks: `flutter analyze`, `dart format --set-exit-if-changed .`, focused tests, and `node assets/translations/standardize.mjs` when `en.json` changed.
2. Stage files by path and commit. Match upstream commit style: sentence-case subject, body with what, why and how it was verified. No generated-by, co-author or tool footers (`AGENTS.md` rule).
3. Push the branch to the connected GitHub repository (`shido275/Obtainium-Nexus`). Open a pull request if the work is not on the default branch yet.
4. Tag a release, build packages for all five targets, and publish a GitHub release with the artifacts and notes:
   - Android: APK (normal and F-Droid flavor, universal and split per ABI) and AAB (normal flavor), signed with the required Android secrets
   - Windows: portable ZIP, MSI installer and EXE installer (Inno Setup), signed when the Windows secrets are set
   - macOS: DMG and ZIP (signed and notarized when keys exist)
   - Linux: AppImage, deb, rpm, Arch package (`pkg.tar.zst`) and tar.gz
   - iOS: IPA, signed when Apple keys exist; otherwise report the blocker
5. Report every target honestly. Build what is possible, publish what builds, and list each blocked target with the reason. Never fake an artifact.

Current state (2027-01-01):

- `.github/workflows/release.yml` runs on manual dispatch. Jobs `build-android`, `build-linux`, `build-windows`, `build-macos` and `build-ios` build the package sets listed above. The `release` job creates the `v<version>` tag and a draft release with `secrets.GITHUB_TOKEN`, and attaches the built files. It does not bump `pubspec.yaml`; the version stays as upstream unless the user says to change it.
- The v1.7.6-nexus.3 run built all five targets on GitHub runners, but its unsigned Android APKs were rejected by Android as invalid packages. The v1.7.6-nexus.4 run adds Android signing secrets, signs and verifies all eight APKs and the AAB, and publishes 20 assets. The v1.7.6-nexus.5 run adds the self-update release-tag match and publishes 20 assets. The v1.7.6-nexus.6 run adds the mobile and desktop visual remake and publishes 20 assets; it shares base version 1.7.6 with nexus.5, so installed builds need one manual APK install to reach it. The v1.7.6-nexus.7 run adds same-base self-update matching for Nexus release tags, stamps the release tag into Android `versionName`, and publishes 20 assets. It shares base version 1.7.6 with nexus.6; builds installed before nexus.7 report only `1.7.6`, so they need one manual APK install. nexus.7 and later report `1.7.6-nexus.N` as `versionName`. The v1.7.6-nexus.8 run fixes Windows installs failing with the bad-download error: the old-download cleanup compared full paths and deleted the just-downloaded file because Windows file listings use backslashes; it now compares base names (`lib/nexus/packages/download_file_cleanup.dart`) and publishes 20 assets. Windows builds on nexus.7 or earlier need one manual install of nexus.8 because the old cleanup also breaks self-update.
- Android APKs/AAB are signed and verified on every release; the workflow fails when the Android secrets are missing. Windows EXE/MSI and iOS IPA remain unsigned until their optional secrets are set. macOS stays ad-hoc signed and Linux packages are not signed. P1 core port code is in place; real-OS smoke tests are still open.
- The tag and version scheme for Nexus builds is still decision 8 in `PLAN.md`.
