# Obtainium Nexus Developer Notes

Fork-only notes. Upstream architecture and rules: `docs/DEVELOPER_GUIDE.md`, `docs/CONTRIBUTING.md`, `AGENTS.md`. Feature plan: `PLAN.md`.

## Brand

- Name: **Obtainium Nexus** (short: Nexus).
- Tagline: "Apps from the source, on every screen."
- Colors: violet family. Icon gradient `#9D5CF5` → `#6D28D9` → `#2B0968`. The app theme seed stays `#6438B5` (`obtainiumThemeColor`).
- Font: Montserrat (already bundled at `assets/fonts/Montserrat-Regular.ttf`).
- Logo: the original Obtainium mark (tilted download arrow) is kept. It now sits on a rounded violet tile with a thin ring and an orbit node.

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
  - `build-android` (ubuntu-latest): unsigned APKs, normal and F-Droid flavors.
  - `build-linux` (ubuntu-latest): `obtainium-nexus-linux-x64.tar.gz` with the bundle, `.desktop` file and icon.
  - `build-windows` (windows-latest): `obtainium-nexus-windows-x64.zip` (portable folder).
  - `build-macos` (macos-latest): `obtainium-nexus-macos-<arch>.zip` (ad-hoc signed app).
  - `build-ios` (macos-latest): `obtainium-nexus-ios-unsigned.ipa`.
  - `release` (ubuntu-latest): waits for all five builds, downloads the files, creates the `v<version>` tag and a draft release, and attaches `*.apk`, `*.tar.gz`, `*.zip` and `*.ipa`.
- Unsigned desktop and iOS packages are build outputs only. Public macOS and iOS builds need the Apple signing setup in P0.10.
- Checked on this Linux machine: `flutter analyze`, `dart format`, and `flutter build bundle --release --target-platform linux-x64` pass. Native builds for Windows, macOS and iOS were not run here.

## Upstream sync (P0.1)

`origin` is the fork (`https://github.com/shido275/Obtainium-Nexus.git`). Upstream is `https://github.com/ImranR98/Obtainium.git`. No second remote was added to this clone; use this fetch path when you need upstream:

```bash
git remote add upstream https://github.com/ImranR98/Obtainium.git   # once
git fetch upstream --tags
git switch freebuff/6e909553c2e277a31b898317   # or main
git merge --no-ff upstream/main
# resolve conflicts, stage by path, commit, verify
```

- Always merge. Never rebase and never force-push a shared branch.
- Keep Android behavior unchanged unless a Nexus patch needs it. New logic stays in `lib/nexus/` behind adapters.
- Do not move `.flutter` by hand; leave the submodule to the dependency-updates workflow.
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
- **P0.10 signing and release inputs:** Android keystore; Windows Authenticode certificate; Apple Developer Program for Developer ID/notarization and iOS signing; Linux packaging/PGP key. CI can only produce unsigned outputs until these are supplied. Details and owner columns are in `docs/NEXUS_P0_FINDINGS.md`.
- **P0.7 desktop storage smoke test is still open:** no real Windows/macOS/Linux app run was possible without native toolchains and a display.

## Background checks and desktop layout (P1.4, P1.5)

- Android and iOS use Workmanager (15-minute periodic task `obtainiumBgUpdateCheck`; iOS Info.plist declares `fetch` background mode and `BGTaskSchedulerPermittedIdentifiers`).
- Windows registers a Task Scheduler job (`ObtainiumNexusBgCheck`), macOS writes a LaunchAgent plist with `StartInterval` 900, Linux writes and enables a systemd user timer. Each runs the app with `--bg-check`, which performs `bgUpdateCheck` headlessly and exits. All three fall back with a logged warning if the OS scheduler command fails.
- Desktop wide windows (>=1080 px) show a navigation rail (Apps, Add, Refresh, Settings). Keyboard shortcuts: Ctrl/Cmd+N add, Ctrl/Cmd+, settings, Ctrl/Cmd+R refresh, Ctrl/Cmd+F focus search. Window title is "Obtainium Nexus"; minimum content size is 800x600 on all desktop runners. Single instance uses a lock file plus loopback socket; extra launches forward deep-link arguments to the running window.
- **Not built yet:** tray icon, minimize-to-tray, and close-to-tray. These need native tray code per OS and were left out because they cannot be compiled or tested in this environment.

## Desktop install and ADB (P1.9, P1.10)

- `lib/nexus/install/adb_installer.dart` resolves `adb` (explicit path, `ANDROID_HOME`, `ANDROID_SDK_ROOT`, then `PATH`), lists devices, installs/uninstalls APKs, and reads installed apps/versions. It is exposed through `AdbInstallerAdapter` and `AdbInstalledAppInventory`.
- On desktop, an APK install opens a device picker for connected ADB devices and installs on the chosen serial. With no device it shows guidance and an option to open the containing folder. No silent installation.
- Other downloaded native installer files use `lib/nexus/install/desktop_install_handoff.dart`: confirm dialog, then `open`/Explorer/UAC hand-off, Linux AppImage launch, or `pkexec` apt/dnf for `.deb`/`.rpm`. Archives reveal the containing folder instead of running.
- iOS installs are not included in P1 (F2/P5); the iOS shell currently supports checks, downloads and export/import.

## iOS shell (P1.6)

- Bundle ID `io.github.shido275.obtainiumnexus`; deployment target, icons and launch screen come from the P0.4 shell.
- `ios/Runner/Info.plist` registers `obtainiumnexus://` and legacy `obtainium://`, enables Files app sharing/in-place opening (`UIFileSharingEnabled`, `LSSupportsOpeningDocumentsInPlace`), declares background `fetch`, and allows HTTP source pages through ATS to match Android cleartext behavior.
- Permission prompts: notifications request alert/sound/badge through `flutter_local_notifications` on iOS. No camera/photo/location permission is requested by current features.
- iOS builds remain unsigned and unverified on a real device.

## P1 status and what is still open

- P1.1–P1.4 and P1.6–P1.7, P1.9–P1.10 code is implemented. P1.5 is partial (no tray/minimize-to-tray).
- Existing unit tests and new platform/adapter tests pass in this Linux environment; the full suite has not been re-run on a real desktop OS or device.
- **Open:** P0.7 real-OS storage smoke test, P0.9 live VirusTotal test, P1.5 tray/minimize-to-tray, P1.8 real-machine smoke tests, and all later phases (P2 sync, P3 URL finder research, P4 converter, P5 IPA sideloading, P6 app manager, P7 link finder).

## Release trigger: "giv it"

When the user says exactly **"giv it"** (and only then), run this checklist:

1. Review `git status` and the diff. Run the needed checks: `flutter analyze`, `dart format --set-exit-if-changed .`, focused tests, and `node assets/translations/standardize.mjs` when `en.json` changed.
2. Stage files by path and commit. Match upstream commit style: sentence-case subject, body with what, why and how it was verified. No generated-by, co-author or tool footers (`AGENTS.md` rule).
3. Push the branch to the connected GitHub repository (`shido275/Obtainium-Nexus`). Open a pull request if the work is not on the default branch yet.
4. Tag a release, build packages for all five targets, and publish a GitHub release with the artifacts and notes:
   - Android APK (normal and F-Droid flavor, universal and split per ABI)
   - Windows (installer or portable ZIP)
   - macOS (DMG, signed and notarized when keys exist)
   - Linux (AppImage, deb and/or tar.gz)
   - iOS (IPA, signed when Apple keys exist; otherwise report the blocker)
5. Report every target honestly. Build what is possible, publish what builds, and list each blocked target with the reason. Never fake an artifact.

Current state (2026-12-26):

- `.github/workflows/release.yml` runs on manual dispatch. Jobs `build-android`, `build-linux`, `build-windows`, `build-macos` and `build-ios` build one package set each. The `release` job creates the `v<version>` tag and a draft release with `GH_ACCESS_TOKEN`, and attaches the built files. It does not bump `pubspec.yaml`; the version stays as upstream unless the user says to change it.
- Desktop and iOS packages are unsigned until signing credentials are supplied (P0.10). P1 core port code is in place, but native Windows/macOS/iOS builds have not been run here and real-OS smoke tests are still open.
- The workflow jobs have not run on GitHub runners yet. The Linux Dart bundle was compiled locally only.
- The tag and version scheme for Nexus builds is still decision 8 in `PLAN.md`.
