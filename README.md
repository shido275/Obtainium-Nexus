<p align="center">
  <img src="./assets/graphics/banner.png" alt="Obtainium Nexus banner" width="100%">
</p>

# Obtainium Nexus

**Apps from the source, on every screen.**

Obtainium Nexus is a fork of [Obtainium](https://github.com/ImranR98/Obtainium) by ImranR98. It keeps the original app and its source engine, and adds cross-platform abilities over time.

> **Status:** the Android app is here with its new name, icon and in-app branding. The new features below are planned in [PLAN.md](./PLAN.md) and not built yet.

## Planned features

- Obtainium Nexus apps for Windows, macOS, Linux and iOS
- Supabase cloud sync across devices
- Custom sources
- APK ↔ AAB converter (best effort)
- IPA sideloading on Apple devices with a desktop helper
- Download manager and app manager for Windows and macOS
- Safe link finder with site checks and pre-download scanning

See [PLAN.md](./PLAN.md) for the phases, dependencies and open choices.

## Installation (Android)

Download the latest APK from the [Releases page](https://github.com/shido275/Obtainium-Nexus/releases).

- Android app ID: `io.github.shido275.obtainiumnexus` (F-Droid flavor: `io.github.shido275.obtainiumnexus.fdroid`).
- Deep link scheme: `obtainiumnexus://`. Old `obtainium://` links still open Nexus.
- Export folder on picker-less devices (TV): `Downloads/Obtainium Nexus/`.

Windows, macOS, Linux and iOS builds now include the shared source engine, update checks, downloads, import/export and platform adapters from P1 (see `PLAN.md` and `docs/NEXUS_DEV.md`). Desktop installs use ADB for Android apps or a confirmed native hand-off; tray/minimize-to-tray and real-device smoke tests are still open. Later phases (sync, converter, IPA sideloading, app manager, link finder) are not built yet.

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
- Nexus builds are not signed with upstream Obtainium's key. Release signing certificates and hashes will be listed here when the signed release pipeline is set up.

## Supported sources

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
- Direct APK Link
- "HTML" (Fallback): Any other URL that returns an HTML page with links to APK files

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
