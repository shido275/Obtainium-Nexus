# Obtainium Nexus – P0 Research Findings

Date: 2026-12-26. Scope: `PLAN.md` P0.1–P0.10. This file records what was actually run here, what comes from plugin declarations, and what still needs a real machine, account or key.

## P0.1 Upstream sync

`origin` is the fork (`https://github.com/shido275/Obtainium-Nexus.git`). Upstream is `https://github.com/ImranR98/Obtainium.git`. Nothing was changed in git config.

Steps to sync upstream (merge, never rebase):

```bash
git remote add upstream https://github.com/ImranR98/Obtainium.git   # once
git fetch upstream --tags
git switch freebuff/6e909553c2e277a31b898317   # or main
git merge --no-ff upstream/main
# resolve conflicts, then:
git add <path> ...
git commit
```

Rules:

- Always merge. Never rebase and never force-push a shared branch.
- Keep upstream behaviour on Android unless a Nexus patch is required. Put new logic in `lib/nexus/` behind small adapters so conflicts stay small.
- Do not move the `.flutter` submodule pointer by hand; leave that to the dependency-updates workflow, as `AGENTS.md` says.
- After a merge, run `flutter analyze`, `dart format --set-exit-if-changed .`, the unit tests and the translation shape test.
- If upstream changed `pubspec.yaml`, run `flutter pub get` in a copied tree and check generated plugin registrants for all five platforms.

Conflict hotspots (fork patches): `lib/providers/settings_provider.dart`, `lib/main.dart`, `lib/pages/apps.dart`, `lib/pages/home.dart`, `lib/pages/settings.dart`, `lib/providers/apps_provider_import_export.dart`, `lib/app_sources/apkmirror.dart`, `pubspec.yaml` (description only), `android/app/build.gradle.kts`, `android/app/src/main/AndroidManifest.xml`, `MainActivity.kt`, `assets/translations/en.json`, `.github/workflows/release.yml`, `docs/DEVELOPER_GUIDE.md`, `README.md`. New files (platform folders, `lib/nexus/`, `PLAN.md`, `docs/NEXUS_*.md`) normally do not conflict.

## P0.2 Platform interfaces

Interfaces live in `lib/nexus/platform/contracts.dart`, with Android/desktop adapters in `platform_services.dart` and OS detection in `nexus_platform.dart`. Android adapters call the existing plugin/provider code; non-Android paths return safe defaults or use desktop/iOS adapters. See `docs/NEXUS_DEV.md` for the file map.

## P0.3 Dependency audit

Source: `pubspec.yaml` and each package's own `pubspec.yaml` in the resolved pub cache (from `/tmp/analyze/.dart_tool/package_config.json`). "Pure Dart" means no `flutter.plugin.platforms` entry. "Keep" means the package is safe to load on that platform; runtime use may still need a guard. Decisions below are recommendations for P1.

Legend for decisions: **keep** / **replace** / **optional** / **hide**.

| Dependency | Plugin targets (from pubspec) | Decision on Windows / macOS / Linux / iOS |
| --- | --- | --- |
| `flutter`, `material_ui`, `material_color_utilities`, `provider`, `http`, `html`, `animations`, `easy_localization`, `intl`, `archive`, `hsluv`, `crypto`, `xml`, `bcrypt`, `equations`, `flex_color_picker`, `markdown`, `flutter_typeahead`, `flutter_markdown_plus`, `logger`, `cupertino_icons` | Pure Dart/assets | keep everywhere |
| `path_provider` | android, ios, linux, macos, windows | keep. Do not use `getExternalStorageDirectory` off Android (guard it). |
| `shared_preferences` | android, ios, linux, macos, windows, web | keep. Use one API style per key (one way to avoid the legacy/async write conflict noted in PLAN). |
| `url_launcher` | android, ios, linux, macos, windows, web | keep |
| `share_plus` | android, ios, linux, macos, windows, web | keep |
| `app_links` | android, ios, linux, macos, windows, web | keep. Add URL scheme config for iOS/macOS. |
| `file_picker` | android, ios, linux, macos, windows, web | keep. Replace SAF calls with file picker on desktop/iOS. |
| `device_info_plus` | android, ios, linux, macos, windows, web | keep, but `androidInfo` is Android-only: guard it. |
| `connectivity_plus` | android, ios, linux, macos, windows, web | keep |
| `battery_plus` | android, ios, linux, macos, windows, web | keep; background guard values may be unknown on some systems. |
| `flutter_local_notifications` | android, ios, macos, linux, windows, web | keep. Need per-platform `InitializationSettings`; Android-only `AndroidNotificationAction`/icon fields are ignored elsewhere. |
| `dynamic_color` | android, linux, macos, windows | keep on Android/Linux/macOS/Windows; **hide** Material You option on iOS. |
| `permission_handler` | android, ios, windows, web | keep Android/iOS/Windows; **hide** notification-permission request on Linux/macOS (unsupported). |
| `webview_flutter` | android, ios, macos | keep Android/iOS/macOS; **replace** with external browser on Windows/Linux. |
| `flutter_archive` | android, ios, macos | keep Android/iOS/macOS; **replace** with pure-Dart `archive` on Windows/Linux (it is already a dependency). |
| `flutter_charset_detector` | android, ios, macos, web | keep Android/iOS/macOS; **replace/hide** on Windows/Linux (fall back to UTF-8 detection or hide option). |
| `workmanager` | android, ios, macos, web | keep Android/iOS/macOS; **replace** on Windows/Linux with OS scheduler adapters (P1.4). |
| `flutter_fgbg` | android, ios | keep Android/iOS; **replace/hide** on desktop (use app lifecycle or tray loop). |
| `fluttertoast` | android, ios, web | keep Android/iOS; **replace** on desktop with SnackBar/in-app message (also used in `settings_provider.dart` and install path). |
| `sqflite` | android, ios, macos | keep Android/iOS/macOS; **replace** on Windows/Linux with `sqflite_common_ffi` (not currently in `pubspec.yaml`). |
| `cronet_http` | android (FFI) | Android only; **keep** Android, use `dart:io` fallback elsewhere (already guarded in `HttpService`). |
| `android_intent_plus` | android | Android only; **guard/hide** elsewhere (open URLs via `url_launcher`). |
| `android_package_installer` | android | Android only; **keep** Android, **replace** with Nexus installer adapters on desktop/iOS. |
| `android_package_manager` | android | Android only; **keep** Android, **replace** with inventory adapter (returns null/empty elsewhere, ADB inventory on desktop per P1.9). |
| `shared_storage` | android | Android only; **replace** with file picker/path provider on desktop/iOS. |
| `android_system_font` | android | Android only; **hide** "detected system font" on other platforms (use Montserrat or default). |
| `shizuku_apk_installer` | android | Android only; **hide** Shizuku settings/installer off Android. |
| `integration_test`, `flutter_test`, `flutter_lints`, `flutter_launcher_icons` (dev) | dev/test tools; launcher icons config is Android | dev only; not shipped. `flutter_launcher_icons` not used at runtime. |

Notes:

- All direct runtime dependencies are open source (MIT/BSD/Apache/GPL-compatible) and already resolved by the lockfile. No proprietary package is added by the audit.
- The `fdroid` flavor must stay free of non-free code: keep `cronet_http`/Play Services paths behind existing `isFdroidBuild`/DCL guards and out of the fdroid dependency graph. Recheck licences on every dependency bump.
- `sqflite_common_ffi` is the one new desktop package needed for SQLite; it is not in `pubspec.yaml` yet. Add it only when the desktop storage path is implemented.

## P0.5 Conversion spike (APK ↔ AAB)

Ran on Linux x64 in `/tmp/p0spike` (not in the repo). Tools downloaded:

- Eclipse Temurin JDK `21.0.13.1+2` (`OpenJDK21U-jdk_x64_linux_hotspot_21.0.13.1_2.tar.gz`, 199 MB; GPLv2 with Classpath Exception).
- `bundletool-all-1.18.3.jar` (32,520,401 bytes; Apache-2.0).
- Android build-tools 35 (`build-tools_r35_linux.zip`, 60 MB; contains `aapt2` 2.19-11948202 and `apksigner`; Android SDK licence, not open source).
- Test APK: F-Droid client 2.0.3 (`org.fdroid.fdroid`, versionCode 2000053, minSdk 24, targetSdk 37), 13 MB, downloaded from `https://f-droid.org/F-Droid.apk` (GPL-3.0).

Commands and results:

1. `aapt2 convert --output-format proto -o sample-proto.apk sample.apk` → exit 0. Output is 11 MB with 973 entries: `AndroidManifest.xml` is protobuf (29,674 bytes vs 29,980 binary), resource table is `resources.pb` (2,407,647 bytes) instead of `resources.arsc`. The old `META-INF/*.RSA`, `*.SF` and `MANIFEST.MF` stay in the proto APK and are now invalid.
2. Repackaged a single base module zip: `manifest/AndroidManifest.xml`, `resources.pb`, `dex/classes*.dex`, `res/`, `assets/`, `lib/`, and other top-level files under `root/`; dropped `META-INF/*.RSA`, `*.SF`, `MANIFEST.MF`.
3. `java -jar bundletool.jar build-bundle --modules=base.zip --output=rebuilt.aab` → exit 0. 11 MB unsigned AAB with `BundleConfig.pb` (10 bytes), `base/dex/classes*.dex`, `base/res/...`, `base/resources.pb`, etc.
4. `java -jar bundletool.jar build-apks --bundle=rebuilt.aab --output=rebuilt.apks --mode=universal` → exit 0, unsigned universal APK with a warning that it is not installable. Re-running with `--ks=debug.keystore --ks-key-alias=androiddebugkey --ks-pass=pass:android --key-pass=pass:android` produced a signed `universal.apk` (12,700,414 bytes).
5. `apksigner verify --verbose --print-certs universal.apk` → `Verifies`; v2 and v3 signatures present (not v1); signed by the generated debug key.
6. `aapt2 dump badging` round-trip: package `org.fdroid.fdroid`, versionCode `2000053`, versionName `2.0.3`, minSdk 24, targetSdk 37 match the original.
7. Content comparison original APK vs round-trip universal APK: 973 → 971 entries. `classes.dex`, `classes2.dex`, `classes3.dex` SHA-256 hashes are identical; all 96 `assets/` entries and all 4 `lib/` entries are present. Differences: the 3 old signature files (`META-INF/CIARANG.RSA`, `.SF`, `MANIFEST.MF`) are gone; bundletool added `res/xml/splits0.xml` (704 vs 703 `res/` entries); `AndroidManifest.xml` and `resources.arsc` bytes differ (proto conversion and re-encoding) though badging values match.
8. ABI splits and app features were not tested (single universal APK). No emulator/device was available, so install and launch were not verified.
9. Extra check: `aapt2 convert --output-format binary -o roundtrip-binary.apk sample-proto.apk` exited 0, but `apksigner verify` failed because the stale `META-INF/CIARANG.*` signature files were still present. Strip old signature files before converting back or signing.

What works / what breaks:

- AAB → APK via `bundletool build-apks` is official and works. Signing with a chosen keystore works (`apksigner` or bundletool `--ks`).
- APK → AAB is not an official conversion. It works for a single universal, non-split APK by converting to proto with `aapt2`, packing a base module zip, and running `bundletool build-bundle`; the result is unsigned and its manifest/resource bytes are re-encoded. It drops the old signature (expected) and bundletool adds `splits0.xml`. Split APKs, APK sets, app features, and unknown root files need separate tests; `root/` files were kept in this test. Output is for local use, not Play upload.
- Engines per platform (recommended from this spike): desktop = `aapt2` + `bundletool` (+ `apksigner` or bundletool signing) with a small Temurin/jlink runtime or system Java; bundle a trimmed JRE later and test size. Android/iOS = no bundled Java runtime; on-device conversion would need a Dart/native implementation or "send to desktop". `jlink` trimming was not tested.

## P0.6 iOS install spike

Routes checked (docs accessed 2026-12-26):

- **SideStore** (GPL-3.0 community fork of AltStore). On-device installer; needs a one-time computer setup with `iloader` and a pairing file, a local VPN app (`LocalDevVPN`) to install apps, and periodic refresh on Wi-Fi. URL scheme: `sidestore://install?url=<download url>` (`https://docs.sidestore.io/docs/advanced/url-schema`). Free Apple Account: max 3 apps at once (including SideStore itself), max 10 App IDs per week (`https://docs.sidestore.io/docs/faq`). Pairing file can expire after iOS updates/resets or randomly and must be reimported (`https://docs.sidestore.io/docs/advanced/pairing-file`).
- **AltStore Classic** (worldwide, AltServer companion on a computer on the same Wi-Fi/USB). URL scheme: `altstore://install?url=<download url>` (and newer `altstore-classic://`). Free Apple Account apps expire after 7 days; max 3 sideloaded apps at a time; refresh needs AltServer or manual refresh (`https://faq.altstore.io/llms-full.txt`, `https://developer.altstore.io/`). **AltStore PAL** is only for EU/Japan/Brazil, needs a paid Apple Developer account and notarized apps, and takes a commission; not a world-wide route.
- **Feather** (GPL-3.0, open source on-device signer/installer for developer certificates; supports AltStore sources). URL schemes: `feather://install/<ipa-download-url>` and `feather://source/<repository-url>`; it can also open a local `.ipa` via the Files/Share sheet (`https://github.com/claration/feather`, `https://deepwiki.com/claration/Feather/2.2-url-scheme-and-deep-link-handling`). It needs a certificate/provisioning profile; users bring their own.
- **TrollStore** only works on specific vulnerable iOS versions; not a general route.
- **Desktop helper**: use the trusted-computer service over USB/Wi-Fi through `libimobiledevice` (`ideviceinstaller`) or `pymobiledevice3`/similar, with the user's signing certificate and provisioning profile. The helper still needs an Apple-signed IPA; it does not bypass Apple signing.

Apple limits and risks:

- Apple's own account page states a free Personal Team can register up to 10 App IDs (expire after 7 days), up to 3 devices (expire after 7 days), install up to 3 apps per device, and provisioning profiles expire 7 days after issue (`https://developer.apple.com/help/account/basics/about-your-developer-account`). A paid Apple Developer Program membership ($99/year) allows longer certificate validity and more devices, but still needs signing and provisioning.
- Every IPA must be signed. A normal iOS app cannot install another app without a helper; on-device routes depend on SideStore/AltStore/Feather/TrollStore and their pairing/VPN/certificate requirements.
- Apple ID passwords must never be stored; app-specific passwords only in memory if a helper signs. Apple account/ToS risk applies to automated signing.
- GPL-3.0 vs Apple distribution: App Store/TestFlight terms and DRM conflict with GPLv3 redistribution; AltStore PAL notarization/marketplace terms also need a legal check. Do not ship an App Store build without that check and source publication.

Recommendation: P5.1 primary route = **hand-off** from Nexus (save IPA and share sheet + `sidestore://install?url=...`, `altstore://install?url=...`, `feather://install/...` if the app is installed). Optional desktop helper for USB/Wi-Fi installs with user-supplied signing credentials, local only. Do not build Apple ID signing into Nexus by default. Note that downloading the IPA on iOS and passing a `file://` path through these schemes is not the same as a remote HTTPS URL; the hand-off UI should support share sheet/Files import for those apps and copy the URL when the file is already hosted.

## P0.7 Desktop storage

What is confirmed (declarations only, from the resolved packages):

- `path_provider` 2.1.6 declares Android, iOS, Linux, macOS and Windows.
- `shared_preferences` 2.5.6 declares Android, iOS, Linux, macOS, Windows and web.
- `sqflite` 2.4.6 declares Android, iOS and macOS only. SQLite on Windows/Linux needs `sqflite_common_ffi` (with `sqlite3_flutter_libs`/bundled SQLite), which is **not** in `pubspec.yaml` today.

Not confirmed here: no Windows, macOS or Linux desktop app was run in this environment (Linux has no GTK development packages and there is no desktop display). No storage smoke test was executed on a desktop OS.

Smoke-test plan for each OS (do on real machines or CI desktop runners later):

1. Add `sqflite_common_ffi` for desktop and open a temp database; create a table, insert, reopen and read.
2. Write, reopen and read a `shared_preferences` key using both the legacy and async APIs only where needed; test app restart persistence.
3. Call `getApplicationSupportDirectory`, `getApplicationDocumentsDirectory` and `getTemporaryDirectory`; create/read/delete a file with non-ASCII name.
4. Repeat for Windows, macOS and Linux, and record results. The desktop checklist in `docs/NEXUS_P1_SMOKE.md` (D4, D5, D6, W6, M8) covers these checks and the expected result table. Until then P0.7 stays open.

## P0.9 Link-scan spike

### Vendor page fetches (plain `curl`, browser User-Agent, redirects followed)

UA used: `Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36`. No logins, captchas or paywalls were touched.

| Page | HTTP | Size | What plain HTML showed | Limits |
| --- | --- | --- | --- | --- |
| `https://nte.perfectworld.com/en/` | 200, same final URL | 16,342 bytes, 20 `<script>` tags, 0 forms/iframes/noscript | No installer links in HTML. External `https://www.perfectworld.com/public/commonData/gamesData/gameDownload/nte-gameDownload.js` (200, 499 bytes) holds `desktop`: `https://ntecdn2.perfectworld.com/clientRes/installer-Global/NTE_Global_common_setup_1.0.6.0423_20260424.exe`, plus `ios`/`googleplay` via `https://nte.onelink.me/...`, PlayStation URL and QR code URL. `downLoad260819.js` builds a popup and one-link URLs with device detection. `robots.txt` returned 200 with an empty body. | Needs JS execution or parsing of linked config scripts; only one Windows `.exe` was visible, no macOS/Linux file in that config. |
| `https://www.7-zip.org/download.html` | 200 | 20,162 bytes, 0 scripts/forms | Static HTML with direct links: 27 `.exe`, 22 `.msi`, `.deb`, archives; e.g. `https://github.com/ip7z/7zip/releases/download/26.06/7z2606-x64.exe` and `.msi`, Linux tar.xz. | Easy for a plain parser; links point to GitHub releases (different host). |
| `https://www.videolan.org/vlc/download-windows.html` | 200 | 9,089 bytes (43,870 decoded), 9 scripts, 4 forms | 8 `.exe`, 3 `.msi`, 5 `.dmg`, 6 `.zip`; direct links under `//get.videolan.org/vlc/3.0.24/...`. | Page is Windows-specific; other OS pages need their own crawl. |
| `https://code.visualstudio.com/Download` | 200 | 12,126 bytes, 10 scripts | Strings for `.dmg/.deb/.rpm/.zip` exist but no direct download `href`s in static HTML; links are built by script/server data. | Needs headless browser or a known download API. |
| `https://www.blender.org/download/` | 403 | 14,733 bytes, `cf-mitigated: challenge` | Cloudflare challenge page, no links. | Blocked for plain fetch. Must fail closed or use a real browser; never bypass the challenge. |

Findings: plain HTTP + HTML parsing works on static vendor pages (7zip, VLC) and can find a vendor's linked JSON/JS config (NTE). Script-built pages (VS Code, NTE popup), JS-only pages and Cloudflare challenges need a headless browser or must be blocked/warned. `robots.txt` returned empty for NTE here but must still be checked before crawling.

### VirusTotal and isolated checks

- The live VirusTotal API test was **not run**: no user-supplied API key is available. From `PLAN.md`: public API limits are 4 requests/minute and 500/day; it must not be used in commercial products without a premium licence; unknown files uploaded are shared with security vendors; URL lookups add the URL to its public dataset; direct upload stops at 32 MB and the large-file flow allows up to 650 MB.
- Proposed client flow for P7: hash lookup first (SHA-256, no upload); URL lookup only when consent and key exist; upload only after separate consent; never ship a shared key; rate-limit locally.
- Isolated-check choice per OS (proposed, not yet built/tested):
  - Windows: Windows Sandbox (`.wsb`, networking/clipboard off) when the edition has it (Pro/Enterprise/Education, not Home); otherwise cloud sandbox.
  - Linux: KVM/QEMU throwaway VM preferred over a container; container is weaker (shared kernel).
  - macOS: cloud sandbox or a separate macOS VM where the licence allows; no built-in throwaway sandbox.
  - Android/iOS: no local desktop-installer sandbox; cloud sandbox/VirusTotal only, otherwise block.
- Default remains fail closed: no pass → file stays in quarantine; the user can override only after an explicit warning.

## P0.10 Release and signing needs

| Target | What is needed | Who supplies | What CI can build now |
| --- | --- | --- | --- |
| Android | Release keystore (JKS/PKCS12) + alias/passwords, optionally PGP key for `sign.sh`; Play Console account if publishing there; F-Droid signs its own builds | User | APKs (normal + fdroid flavors) and AAB; release workflow requires Android signing secrets and fails if they are missing |
| Windows | Authenticode code-signing certificate (OV/EV) and password/token; optional timestamp server; installer maker (MSIX/winget/Inno optional) | User (certificate authority purchase) | Portable ZIP, EXE and MSI, signed when the Windows signing secrets are set; otherwise unsigned |
| macOS | Apple Developer Program ($99/year), Developer ID Application certificate, notarization credentials (Apple ID app-specific password or API key), `codesign`/`notarytool`/`stapler` steps | User (Apple) | Ad-hoc signed ZIP (`CODE_SIGN_IDENTITY = "-"`); not notarized |
| iOS | Apple Developer Program team, distribution certificate, provisioning profile, device UDIDs/TestFlight or AltStore/SideStore route; GPL-3.0 legal check before TestFlight/App Store | User (Apple) | IPA, signed when the iOS signing secrets are set; otherwise unsigned (`flutter build ios --release --no-codesign`) |
| Linux | Package formats (tar.gz/deb/rpm/AppImage), optional PGP/minisign release signing key | User (signing key choice) | `obtainium-nexus-linux-x64.tar.gz` with desktop file and icon |

The release workflow requires repository secrets for Android signing (names and behavior in "Release signing" in `docs/NEXUS_DEV.md`) and fails when they are missing, so it does not publish unsigned Android APKs. Windows and iOS secrets remain optional; without them those jobs build unsigned outputs. macOS stays ad-hoc signed and Linux packages stay unsigned.
