<p align="center">
  <img src="./assets/graphics/banner.png" alt="Obtainium Nexus banner" width="100%">
</p>

# Obtainium Nexus

**Apps from the source, on every screen.**

[![Latest release](https://img.shields.io/github/v/release/shido275/Obtainium-Nexus?label=release&color=6438B5)](https://github.com/shido275/Obtainium-Nexus/releases/latest)
[![License: GPL-3.0](https://img.shields.io/badge/license-GPL--3.0-6438B5.svg)](./LICENSE.txt)
[![Platforms](https://img.shields.io/badge/platforms-Android%20%7C%20iOS%20%7C%20Windows%20%7C%20macOS%20%7C%20Linux-6438B5.svg)](#installation)
[![Flutter 3.44+](https://img.shields.io/badge/Flutter-3.44%2B-6438B5.svg?logo=flutter&logoColor=white)](https://flutter.dev)

Obtainium Nexus is a cross-platform fork of [Obtainium](https://github.com/ImranR98/Obtainium) by ImranR98. It keeps the original app and its source engine, and adds Windows, macOS, Linux and iOS builds plus the tools below.

> **Project status:** The planned features are in place with unit and widget tests on Linux. **Settings → Cloud sync** holds optional account sync and the community catalog, and **Settings → Tools** holds the new tools. Real-device and real-OS checks, a live Supabase project, and live VirusTotal, Google Safe Browsing and vendor-site calls are still open. See [PLAN.md](./PLAN.md) for the checklist and [docs/NEXUS_DEV.md](./docs/NEXUS_DEV.md) for details.

## Features

- **One app on every screen:** Android (phones, tablets and Android TV), Windows, macOS, Linux and iOS builds share the source engine, tracked app data, update checks, downloads and import/export. Background update checks use Workmanager on Android and iOS and Task Scheduler, launchd or a systemd user timer on desktop.
- **Host-aware package downloads:** GitHub, GitLab/Forgejo, SourceForge, SourceHut, Jenkins, HTML and direct-link sources pick the asset for the running OS: APK containers on Android, `.exe`/`.msi`/`.msix`/`.appx` on Windows, `.dmg`/`.pkg` on macOS, `.deb`/`.rpm`/`.AppImage`/`.flatpak` on Linux and `.ipa` on iOS. Mixed asset lists keep an APK fallback for desktop ADB installs, and an explicit APK filter still wins.
- **Optional cloud sync:** **Settings → Cloud sync** connects your own Supabase project with its URL and anon key, signs in with an email code or magic link, and syncs shared app fields and portable settings while the app is open. The page shows sync status, conflict choices, sign-out, **Erase my cloud copy** and account deletion, plus a read-only community catalog with report. Sync is off by default and normal use needs no account. Database migrations and the delete-account function live in `supabase/`.
- **Custom sources:** Versioned JSON definitions with a host allow-list, request steps, variables, extractors and asset filters. The page provides a template, a validator, a tester and `obtainiumnexus://custom-source?...` import links. No shell or script execution.
- **Social feed:** RSS, Atom and RDF reader with default Obtainium GitHub releases and GitLab tags feeds, custom feed URLs, offline cache, refresh and open/copy actions. Open it from the desktop sidebar on wide windows, the Social feed button in phone layouts, or **Settings → Tools**.
- **APK ↔ AAB converter:** AAB to universal or split APKs with optional signing, and best-effort APK to AAB. It uses system Java, `aapt2` and `bundletool`; converted APKs go to the Android installer, ADB on desktop, or save/share elsewhere. No Java runtime is bundled.
- **AAB Installer (Android and desktop):** On Android, converts a `.aab` to signed split APKs on-device and installs them, without Java, bundletool, ads or network calls. It creates a local RSA signing key on first run, and later updates need the same key. On desktop it converts a universal APK with system Java, bundletool and keytool, then hands it to ADB or share.
- **IPA hand-off (iOS and desktop helper):** Save, share or open an `.ipa` in SideStore, AltStore or Feather, or install with TrollStore when present. Add AltStore/SideStore repositories as sources, read IPA versions, and mark manual installs. The desktop helper lists USB/Wi-Fi devices, signs with `zsign` using your certificate, profile and password (kept in memory only), installs with `ideviceinstaller` after consent, and tracks apps due under the 7-day refresh policy. No Apple ID sign-in.
- **Download manager:** Persistent queue, segmented downloads with resume after restart, schedules, batch links, clipboard watch, proxy, speed limit and SHA-256 checks. Desktop builds can **Start Obtainium Nexus at login**. Tracked-app downloads still use the existing downloader.
- **System apps (Windows and macOS):** Lists installed apps from Windows uninstall entries, MSIX/Store and winget, or from macOS Applications, Homebrew and readable App Store apps. Actions are consent-gated: launch, uninstall, install and update. The Tracked tab links a tracked app to an installed copy for version comparison.
- **Link finder:** Site checks (HTTPS, certificate, redirects, `robots.txt`, domain age, page signs), installer discovery, quarantine, SHA-256 and optional VirusTotal or Google Safe Browsing lookups with your own keys, remote blocklist updates, signature metadata and isolated-check planning. It fails closed: only an explicit release moves a file out of quarantine, nothing is auto-installed, and a clean result is not proof of safety.
- **Desktop integration:** Branded sidebar on desktop windows at least 1080 px wide, optional minimize to tray (off by default), single-instance window with deep-link forwarding, and shortcuts `Ctrl/Cmd+N` (add), `Ctrl/Cmd+,` (settings), `Ctrl/Cmd+R` (refresh) and `Ctrl/Cmd+F` (search).

## Installation

<p align="center">
  <a href="https://github.com/shido275/Obtainium-Nexus/releases/latest">
    <img src="./assets/graphics/badge_obtainium.png" alt="Get Obtainium Nexus on GitHub Releases" height="80">
  </a>
</p>

Download the latest build from the [Releases page](https://github.com/shido275/Obtainium-Nexus/releases/latest).

| Platform | Release files | Notes |
| --- | --- | --- |
| Android | `app-release.apk` (universal) and `app-<abi>-release.apk` (`arm64-v8a`, `armeabi-v7a`, `x86_64`) | Signed. Use `app-arm64-v8a-release.apk` for most phones. |
| Android (F-Droid flavor) | `app-fdroid-release.apk` (universal) and `app-<abi>-fdroid-release.apk` | Signed with the same key. Separate app ID. |
| Android (AAB) | `app-release.aab` | Normal flavor. |
| Windows | `obtainium-nexus-windows-x64.zip`, `obtainium-nexus-windows-x64-setup.exe`, `obtainium-nexus-windows-x64.msi` | x64. Portable ZIP, Inno Setup installer and MSI. Signed only when the optional Windows signing secrets are set; otherwise SmartScreen may warn. |
| macOS | `obtainium-nexus-macos-x86_64.dmg`, `obtainium-nexus-macos-x86_64.zip` | Intel (`x86_64`) build, ad-hoc signed. |
| Linux | `obtainium-nexus-<version>-x86_64.AppImage`, `obtainium-nexus_<version>_amd64.deb`, `obtainium-nexus-<version>-1.x86_64.rpm`, `obtainium-nexus-<version>-1-x86_64.pkg.tar.zst`, `obtainium-nexus-linux-x64.tar.gz` | x64. Not signed. |
| iOS | `obtainium-nexus-ios-unsigned.ipa`, or `obtainium-nexus-ios.ipa` when the iOS signing secrets are set | An unsigned IPA needs your own signing or a sideloading app (SideStore, AltStore, Feather, or TrollStore on supported iOS versions). |

### App IDs

| Platform | App ID |
| --- | --- |
| Android | `io.github.shido275.obtainiumnexus` |
| Android (F-Droid flavor) | `io.github.shido275.obtainiumnexus.fdroid` |
| iOS | `io.github.shido275.obtainiumnexus` |
| macOS | `io.github.shido275.obtainiumnexus` |
| Windows | `io.github.shido275.obtainiumnexus` |
| Linux | `io.github.shido275.obtainiumnexus` |

- **Deep link scheme:** `obtainiumnexus://`. Old `obtainium://` links still open Nexus.
- **TV export folder:** `Downloads/Obtainium Nexus/`. Exports in the legacy `Downloads/Obtainium/` folder are still listed on TV for import. New exports go to the Nexus folder.
- **Desktop installs:** APKs install over ADB to a device you pick. Native packages open a confirm dialog or the system handler.
- **Debug builds:** Android debug builds use `io.github.shido275.obtainiumnexus.debug`.

### Switching from Obtainium

Nexus has its own Android app ID and signing key, so it installs beside Obtainium. The two apps do not share data.

1. In Obtainium, use Import/export to export your apps. Include settings if you want them.
2. Install Obtainium Nexus from the Releases page. Obtainium stays installed.
3. In Nexus, import the file from Obtainium. Your tracked apps appear, plus settings if you included them. Credentials come across only if the export included them.
4. Check the list. Remove the old Obtainium self-tracking entry if you want; Nexus tracks itself from first run.
5. Uninstall Obtainium when you are ready. Its data goes with it, so keep the export file first.

Migration notes:

- Old exports stay in `Downloads/Obtainium/`. Nexus writes new TV exports to `Downloads/Obtainium Nexus/`, and still lists files from both folders for import on TV.
- Shared config links from [apps.obtainium.imranr.dev](https://apps.obtainium.imranr.dev) use `obtainium://`. Nexus still accepts that scheme. If Obtainium is also installed, Android asks which app should open the link.
- Nexus builds are not signed with upstream Obtainium's key. Android releases are signed with the Nexus release key from GitHub Actions secrets; the workflow fails if those secrets are missing. Windows and iOS releases are signed only when their optional signing secrets are set; macOS builds are ad-hoc signed and Linux packages are not signed. Secret names and steps are in [docs/NEXUS_DEV.md](./docs/NEXUS_DEV.md#release-signing).
- Android release signing certificate fingerprints: SHA-256 `3F:46:36:96:FF:64:59:F6:F1:AA:E0:D8:8B:79:36:A5:64:40:DD:8B:47:94:89:08:55:F0:C5:34:07:5C:8D:47`; SHA-1 `92:8C:84:9B:1E:1E:2A:03:40:82:A1:68:CD:0C:76:D0:ED:80:16:B1`.

## Supported sources

Built-in sources, plus custom JSON sources and AltStore/SideStore repositories. GitHub, GitLab/Forgejo, SourceForge, SourceHut, Jenkins, HTML and direct-link sources select packages for the running OS. GitHub, GitLab, HTML and direct-link sources also pick `.ipa` files.

- Open Source - General:
  - [GitHub](https://github.com/)
  - [GitLab](https://gitlab.com/)
  - [Forgejo](https://forgejo.org/) ([Codeberg](https://codeberg.org/))
  - [F-Droid](https://f-droid.org/)
  - Third Party F-Droid Repos
  - [IzzyOnDroid](https://android.izzysoft.de/)
  - [SourceHut](https://git.sr.ht/)
- Other - General:
  - [APKPure](https://apkpure.net/)
  - [Aptoide](https://aptoide.com/)
  - [Uptodown](https://uptodown.com/)
  - [itch.io](https://itch.io/)
  - [Huawei AppGallery](https://appgallery.huawei.com/)
  - [Tencent App Store](https://sj.qq.com/)
  - [vivo App Store (CN)](https://h5.appstore.vivo.com.cn/)
  - [RuStore](https://rustore.ru/)
  - [Farsroid](https://www.farsroid.com)
  - [Samsung Galaxy Store](https://galaxystore.samsung.com/)
  - [LiteAPKs](https://liteapks.com/)
  - [APK4Free](https://apk4free.net/)
  - [CoolApk](https://coolapk.com/)
  - [SourceForge](https://sourceforge.net/)
  - Jenkins Jobs
  - [APKMirror](https://apkmirror.com/) *(Track-Only)*
  - [RockMods](https://rockmods.net/) *(Track-Only)*
- Other - App-Specific:
  - [Telegram App](https://telegram.org/)
  - [Neutron Code](https://neutroncode.com/)
- Direct file link (APK, IPA and host OS packages)
- "HTML" (Fallback): Any other URL that returns an HTML page with links to packages for the host OS or APK files

## Finding app configurations

Crowdsourced app configurations live at [apps.obtainium.imranr.dev](https://apps.obtainium.imranr.dev). The upstream project runs that site. Nexus still accepts these `obtainium://` config links. When you connect your own Supabase project, **Settings → Cloud sync** also shows a read-only community catalog.

## Building from source

Requirements: Flutter 3.44 or newer (Dart 3.12) and, for Android builds, the Android SDK. A pinned Flutter checkout is in the `.flutter` submodule (`git submodule update --init`); use `./.flutter/bin/flutter` when it is present.

```sh
flutter pub get
flutter analyze --no-pub
dart format --set-exit-if-changed .
flutter test --no-pub
./tool/e2e.sh --help   # emulator and device suites
```

Fork notes, release signing and packaging steps are in [docs/NEXUS_DEV.md](./docs/NEXUS_DEV.md). The architecture guide is [docs/DEVELOPER_GUIDE.md](./docs/DEVELOPER_GUIDE.md).

## Contributing and docs

- [PLAN.md](./PLAN.md) - feature plan and checklist
- [docs/NEXUS_DEV.md](./docs/NEXUS_DEV.md) - brand, fork notes, release signing and release steps
- [docs/DEVELOPER_GUIDE.md](./docs/DEVELOPER_GUIDE.md) - architecture guide
- [docs/CONTRIBUTING.md](./docs/CONTRIBUTING.md) - code style, logging, translations and AI policy
- [AGENTS.md](./AGENTS.md) - repository rules for contributors and coding agents

## Links

- [Website](https://shido275.github.io/Obtainium-Nexus/)
- [Releases](https://github.com/shido275/Obtainium-Nexus/releases)
- [Issues](https://github.com/shido275/Obtainium-Nexus/issues)
- Upstream Obtainium: [source](https://github.com/ImranR98/Obtainium), [wiki](https://wiki.obtainium.imranr.dev/) ([repository](https://github.com/ImranR98/Obtainium-Wiki)), [website](https://obtainium.imranr.dev) ([repository](https://github.com/ImranR98/obtainium.imranr.dev))
- [Obtainium 101](https://www.youtube.com/watch?v=0MF_v2OBncw)
- [How to Use Obtainium: Beginner to Advanced Guide](https://www.youtube.com/watch?v=BlzdK-L5wFg)
- [Crowdsourced app configurations](https://apps.obtainium.imranr.dev/) ([repository](https://github.com/ImranR98/apps.obtainium.imranr.dev))
- ["Verified Apps"](https://github.com/privacyguides/verified-apps-android)
- [Side Of Burritos - You should use this instead of F-Droid](https://youtu.be/FFz57zNR_M0)

## Limitations

- Some sources use web scraping, which can break when a site changes. More reliable methods are not always available.
- **Settings → Cloud sync** is the only sync screen in this build. The AES-256-GCM folder/WebDAV file transport stays in the code and tests, with no settings entry. Sync runs only while the app is open. You supply and configure your own Supabase project, apply the migrations in `supabase/migrations/` and deploy the `supabase/functions/delete-account/` function.
- The Download manager queue uses JSON files, not SQLite. Tracked-app downloads still use the existing downloader. Download notifications and silent mode are not connected, and the tray menu has only Show and Quit.
- The converter needs system Java, `aapt2` and `bundletool`; no Java runtime is bundled. iOS can sideload IPAs but has no Apple ID sign-in.
- A clean link scan is not proof that a file is safe. Nothing installs without your consent.
- Real-device and real-OS checks are still open: Android device/emulator runs, Windows/macOS/Linux GUI and tray runs, and iPhone runs. A live Supabase project, live VirusTotal or Google Safe Browsing calls, live vendor-site scans and live remote blocklist checks were not run. The open items are tracked in [PLAN.md](./PLAN.md).

## License

GPL-3.0. See [LICENSE.txt](./LICENSE.txt). Obtainium Nexus is based on Obtainium by ImranR98.
