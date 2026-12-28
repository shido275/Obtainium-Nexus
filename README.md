<p align="center">
  <img src="./assets/graphics/banner.png" alt="Obtainium Nexus banner" width="100%">
</p>

# Obtainium Nexus

**Apps from the source, on every screen.**

Obtainium Nexus is a fork of [Obtainium](https://github.com/ImranR98/Obtainium) by ImranR98. It keeps the original app and its source engine, and adds cross-platform abilities over time.

> **Status:** the app carries its new name, icon and in-app branding, the P1 cross-platform core, optional encrypted sync and the P2–P7 features below. Open checks and remaining gaps are tracked in [PLAN.md](./PLAN.md).

## Features

- Obtainium Nexus for Android, Windows, macOS, Linux and iOS
- Host-aware package support: GitHub, GitLab/Forgejo, SourceForge, SourceHut, Jenkins, HTML and direct links select Windows (`.exe`/`.msi`/`.msix`/`.appx`), macOS (`.dmg`/`.pkg`), Linux (`.deb`/`.rpm`/`.AppImage`/`.flatpak`) or iOS (`.ipa`) assets for the running OS, with APK fallback for ADB on desktop and custom-source format filters for each package type
- Optional end-to-end encrypted sync using a folder you control or your own WebDAV server (no account required)
- Optional cloud account sync and read-only community catalog backed by your own Supabase project (off by default)
- Custom sources with a versioned JSON definition, editor, tester and runtime registration
- Social feed (RSS, Atom and RDF) with default GitHub and GitLab release feeds, custom feed URLs, offline cache, refresh, and open/copy actions
- APK ↔ AAB converter (best effort, desktop tooling or save/share)
- AAB Installer: on-device `.aab` to signed split APKs and install, with no ads and no Play Store
- IPA hand-off to SideStore/AltStore/Feather, AltStore/SideStore repositories, IPA version reading and a desktop helper planner
- Download manager (queue, segmented resume, schedule, batch links) and a System Apps manager for Windows and macOS
- Link finder with site checks, installer discovery, quarantine, SHA-256 and VirusTotal hash lookup, optional isolated-check planning and fail-closed release

The new tools live under **Settings → Tools**. See [PLAN.md](./PLAN.md) for the phases, dependencies and open checks.

## Installation (Android)

Download the latest APK from the [Releases page](https://github.com/shido275/Obtainium-Nexus/releases).

- Android app ID: `io.github.shido275.obtainiumnexus` (F-Droid flavor: `io.github.shido275.obtainiumnexus.fdroid`).
- Deep link scheme: `obtainiumnexus://`. Old `obtainium://` links still open Nexus.
- Export folder on picker-less devices (TV): `Downloads/Obtainium Nexus/`.

Windows, macOS, Linux and iOS builds include the shared source engine with host-aware package selection, update checks, downloads, import/export and platform adapters from P1 (see `PLAN.md` and `docs/NEXUS_DEV.md`). Desktop installs use ADB for Android apps or a confirmed native hand-off, and a "Minimize to tray" option keeps the app in the system tray. Native tray code and real-device smoke tests are still unverified on real machines. Automated desktop build checks run in `.github/workflows/desktop-checks.yml`; the manual check steps are in [`docs/NEXUS_P1_SMOKE.md`](docs/NEXUS_P1_SMOKE.md). Settings → Cloud sync is the single sync entry: it signs in to an optional Supabase account and keeps apps and portable settings in sync with automatic push/pull, status, conflict choices, sign-out and erase-cloud-copy controls, and it works local-first without an account for normal app use. The shared sync engine also keeps the encrypted folder/WebDAV transport tests. Settings → Tools opens Custom sources, Social feed, Convert, AAB Installer, Downloads, Link finder and System apps (Windows/macOS); these full pages use direct routes. These features are covered by unit/widget tests on Linux; real-OS/device runs, a live Supabase project and live VirusTotal calls were not available in this environment, and host conversion checks used system JDK 17, aapt2 and bundletool 1.18.3. The two default social feed URLs were fetched and parsed on 2026-12-27. The remaining checks stay open in `PLAN.md`. The optional Supabase backend uses migrations in `supabase/migrations/` and the `supabase/functions/delete-account/` Edge Function, with the user's own project URL and anon key.

| Platform | App ID |
| --- | --- |
| Android | `io.github.shido275.obtainiumnexus` |
| iOS | `io.github.shido275.obtainiumnexus` |
| macOS | `io.github.shido275.obtainiumnexus` |
| Windows | `io.github.shido275.obtainiumnexus` |
| Linux | `io.github.shido275.obtainiumnexus` |

### Switching from Obtainium

Nexus has its own Android app ID, so it installs beside Obtainium. The two apps do not share data.

1. In Obtainium, use Import/export to export your apps. Include settings if you want them.
2. Install Obtainium Nexus from the Releases page. Android keeps Obtainium in place.
3. In Nexus, import the file from Obtainium. Your tracked apps appear, plus settings if you included them.
4. Check the list. Remove the old Obtainium self-tracking entry if you want; Nexus tracks itself from first run.
5. Uninstall Obtainium when you are ready. Its data goes with it, so keep the export file first.

Migration notes:

- Old exports stay in `Downloads/Obtainium/`. Nexus writes new TV exports to `Downloads/Obtainium Nexus/`, and still lists files from both folders for import on TV.
- Shared config links from [apps.obtainium.imranr.dev](https://apps.obtainium.imranr.dev) use `obtainium://`. Nexus still accepts that scheme. If Obtainium is also installed, Android asks which app should open the link.
- Nexus builds are not signed with upstream Obtainium's key. Android releases are signed with the release key in GitHub Actions secrets; the workflow fails if those secrets are missing. Windows and iOS releases are signed when their optional signing secrets are set. Secret names and steps are in [docs/NEXUS_DEV.md](docs/NEXUS_DEV.md#release-signing).
- Android release signing certificate fingerprints: SHA-256 `3F:46:36:96:FF:64:59:F6:F1:AA:E0:D8:8B:79:36:A5:64:40:DD:8B:47:94:89:08:55:F0:C5:34:07:5C:8D:47`; SHA-1 `92:8C:84:9B:1E:1E:2A:03:40:82:A1:68:CD:0C:76:D0:ED:80:16:B1`.

## Supported sources

Built-in sources plus custom JSON sources and AltStore/SideStore repositories. GitHub, GitLab, HTML and direct-link sources also pick `.ipa` files.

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

Crowdsourced app configurations live at [apps.obtainium.imranr.dev](https://apps.obtainium.imranr.dev). The upstream project runs that site.

## Upstream links

- [Obtainium Wiki](https://wiki.obtainium.imranr.dev/) ([repository](https://github.com/ImranR98/Obtainium-Wiki))
- [Obtainium 101](https://www.youtube.com/watch?v=0MF_v2OBncw)
- [How to Use Obtainium: Beginner to Advanced Guide](https://www.youtube.com/watch?v=BlzdK-L5wFg)
- [Website](https://obtainium.imranr.dev) ([repository](https://github.com/ImranR98/obtainium.imranr.dev))
- ["Verified Apps"](https://github.com/privacyguides/verified-apps-android)
- [Side Of Burritos - You should use this instead of F-Droid](https://youtu.be/FFz57zNR_M0)

## Contributing / Developing

- [PLAN.md](./PLAN.md) - feature plan and checklist
- [docs/NEXUS_DEV.md](./docs/NEXUS_DEV.md) - fork brand assets, identity notes and the release trigger
- [docs/DEVELOPER_GUIDE.md](./docs/DEVELOPER_GUIDE.md) - upstream architecture guide
- [docs/CONTRIBUTING.md](./docs/CONTRIBUTING.md) - upstream contribution rules

## Limitations

- For some sources, data is gathered using Web scraping and can easily break due to changes in website design. In such cases, more reliable methods may be unavailable.

## License

GPL-3.0. See [LICENSE.txt](./LICENSE.txt). Obtainium Nexus is based on Obtainium by ImranR98.
