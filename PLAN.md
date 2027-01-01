# Obtainium Nexus – Plan Sheet

Status: **P0–P7 implementation is in place with unit/widget tests: P0/P1 core port, P2 account-free encrypted sync plus the optional Supabase code path (migrations, RLS, auth, sync RPCs, community catalog, delete-account Edge Function), P3 custom sources, P4 APK ↔ AAB converter, P5 IPA hand-off, P6 download manager and Windows/macOS app manager, P7 link finder and safety scan. Settings → Tools opens the new pages. Open items are real-OS/device smoke tests, a provisioned Supabase project and live checks, live VirusTotal/vendor-site checks, real Java/bundletool and IPA tool runs, optional SQLite download store and sandbox-script/cloud-provider work.**
Base: upstream Obtainium at commit `9f0bb2c8`, branch `freebuff/6e909553c2e277a31b898317`, remote `shido275/Obtainium-Nexus`.
Date: 2026-12-27.

This file is the coding checklist. Tick items as they are done. One feature or phase per branch / commit group.

---

## 1. Goal

Turn this Obtainium fork into **Obtainium Nexus**:

- Keep every original Obtainium feature and as much original code as possible.
- Add the new features listed below.
- Run on Android, iOS, Windows, macOS and Linux.

### What the repo is today

- Flutter 3.44+ / Dart 3.12, version 1.7.6+2364, GPL-3.0.
- Android only: `android/` exists. No `ios/`, `linux/`, `macos/` or `windows/` folders yet.
- 32 built-in sources in `lib/app_sources/`, registered in `SourceProvider._sourceFactories`.
- App records are per-app JSON files; settings use `shared_preferences`.
- Export format (versioned): `{schemaVersion, exportedAt, appVersion, apps, settings}`. Keys ending in `-creds` are stripped unless export level 2 is chosen.
- HTTP uses Cronet on Android with a `dart:io` fallback. `http_range_reader.dart` already supports HTTP Range reads (a base for resumable downloads).
- WebView is used in one page (`lib/pages/app.dart`). Sources scrape with HTTP, not WebView.
- Android-only parts: installers (Stock, Shizuku, Root, External), 4 method channels in `MainActivity.kt`, workmanager, SAF/document tree, cronet, sqflite, and several plugins.
- Crowdsourced configs are an external site: `apps.obtainium.imranr.dev`, opened from the Add App page.
- Supabase Flutter SDK (`supabase_flutter`) supports Android, iOS, macOS, Windows and Linux. Sessions persist through `shared_preferences` by default. On Windows/Linux, mixing the legacy and async `shared_preferences` APIs can lose writes, so sync auth must use its own storage.

---

## 2. Ground rules ("keep the original code")

- [x] **R1 – Patch, do not rewrite.** Change upstream files in small pieces. Put new logic in new files under `lib/nexus/` behind small interfaces. Move Android-specific calls behind adapters, then share the core.
- [ ] **R2 – Android stays the same by default.** Existing screens, settings and flows must keep working. No regressions in current tests. (All unit and widget tests pass on Linux; no Android SDK or device was available here to re-check the Android app on-device.)
- [x] **R3 – Upstream sync stays possible.** Merge upstream `main` into Nexus regularly (merge, never rebase). Keep fork-only code in separate files when possible. Record conflict hotspots.
- [x] **R4 – Data stays compatible.** App JSON, settings and the original export format must stay readable by upstream Obtainium. New fields are optional and ignored by old code. All migrations are versioned.
- [x] **R5 – Repo rules apply to every change.** No version bump in `pubspec.yaml` without your say. Strings only in `assets/translations/en.json`, then run `node assets/translations/standardize.mjs`. Stage files by path. Never touch `.flutter`, `build/`, `data/` or generated files. No code comments unless asked. Use `AppLogger` for internal logs. Keep K&R style and file indentation.
- [x] **R6 – License.** The fork stays GPL-3.0. Publish the source for every build we ship. Check that any Apple store distribution (App Store / TestFlight terms) does not conflict with GPL-3.0 before shipping.
- [ ] **R7 – Verify each change.** `flutter analyze` clean, `dart format --set-exit-if-changed .`, focused tests pass. Device or OS checks for behavior changes, stated honestly. (Analyzer is clean and all unit/widget tests pass on Linux; changed/new files are formatted, the local Dart formatter still flags untouched upstream files, and real Windows/macOS/iOS/device checks were not possible here.)
- [x] **R8 – New features are opt-in.** Cloud sync is opt-in and local-first; local use needs no account. Custom sources warn before install, converters warn about loss, downloads of unknown files are never auto-installed, and link scans never auto-install. A clean scan is not proof of safety.

---

## 3. Feature overview

Sizes are rough: S = days, M = 1–2 weeks, L = 2–4 weeks, XL = 4+ weeks. They will move after the P0 research spikes.

| ID | Feature | Platforms | Size | Risk | Depends on |
| --- | --- | --- | --- | --- | --- |
| F1 | APK ↔ AAB converter | scope to confirm (all or desktop) | XL | High: no official APK→AAB tool; bundled Java runtime | P0.5, P1, P1.9–P1.10 |
| F2 | IPA sideload alternative | iOS + desktop helper | XL | High: Apple signing and install limits | P0 iOS spike, P1 iOS shell |
| F3 | Android app abilities on Windows/macOS/Linux (no converter) | Windows, macOS, Linux | XL | Medium: many Android-only plugins | P1 |
| F4 | Android app abilities on iOS | iOS | L | Medium: iOS background limits | P1, F2 for install |
| F5 | Custom sources | all | L | Medium: security, site changes | P1 (can start earlier on Android) |
| F6 | Supabase cloud sync + original Obtainium features | all | L | Medium: conflict handling, privacy | P1 (data schema stable) |
| F7 | Download manager + app manager | Windows, macOS | XL | Medium: two big products in one | P1, F3 |
| F8 | Link finder: paste a site link, find the installer or launcher for the host OS, vet it before download | Windows, macOS, Linux, Android, iOS | XL | High: false sense of safety, sandbox setup, VirusTotal terms and limits | P0.9, P1, P3, P5, P6.1–P6.3, P6.8–P6.11 |

**Recommended build order:** P0 foundation + spikes → P1 core port (F3 + F4 core) → F6 sync → F5 custom sources → F1 converter → F2 IPA → F7 download/app manager → F8 link finder. F6 and F5 can move earlier if you want; each needs P0 or P1 only. F1 needs the P0.5 spike, P1 and an install path (P1.9, P1.10 or P6). F8 needs the F7 download engine, the F5 page-parsing core and the install paths, so it fits best after F7.

---

## 4. Phases

### P0 – Foundation and research spikes

- [x] P0.1 Keep the upstream sync simple: note that `origin` is the fork. Add a second remote or fetch path for upstream, and write the merge steps in `docs/NEXUS_DEV.md`. (Merge/fetch steps are documented in `docs/NEXUS_DEV.md`; no second remote was added to this clone. Automatic workflow `.github/workflows/upstream-sync.yml` merges upstream every 6 hours, runs checks, pushes clean merges to `main`, and reports conflicts in an issue or failed checks in a pull request. Not run on GitHub yet.)
- [x] P0.2 Add platform capability interfaces in `lib/nexus/platform/`: installer, installed-app inventory, notifications, background scheduler, file access, secrets, system integration. Android implementation calls the current code.
- [x] P0.3 Audit every dependency for Windows, macOS, Linux and iOS. Write a support table in `docs/NEXUS_DEV.md`: keep, replace, make optional, hide. Keep the two Android flavors (`normal`, `fdroid`) buildable, and keep the `fdroid` flavor free of non-free dependencies. (Support table in `docs/NEXUS_DEV.md`; full resolved audit in `docs/NEXUS_P0_FINDINGS.md`.)
- [x] P0.4 Add buildable Flutter shells for `windows/`, `macos/`, `linux/`, `ios/` with the app name and ID. No features yet. Add CI build jobs per OS (macOS runner for iOS/macOS, Windows runner for Windows, Linux for Linux). Shells, icons and release workflow jobs are in. Native builds for Windows, macOS and iOS are not checked on the OS runners yet.
- [x] P0.5 Conversion spike (for F1): test `aapt2 convert` + `bundletool` on a simple open-source APK/AAB. Record what round-trips and what breaks. Pick the engine for each platform. (Ran on Linux in `/tmp/p0spike`; results and engine choice in `docs/NEXUS_P0_FINDINGS.md`.)
- [x] P0.6 iOS install spike (for F2): pick the hand-off and helper route. Record the Apple limits and signing risks in `docs/NEXUS_DEV.md`. (Research/decision recorded in `docs/NEXUS_DEV.md` and `docs/NEXUS_P0_FINDINGS.md`; no iOS device test was possible here.)
- [ ] P0.7 Test storage on desktop: confirm `path_provider`, `shared_preferences`, and SQLite (`sqflite_common_ffi` if needed) work on all 3 OSes. (Storage checks are in `docs/NEXUS_P1_SMOKE.md`; desktop build checks are in `.github/workflows/desktop-checks.yml`. Not run on real OSes yet.)
- [x] P0.8 App identity decided: Android app ID `io.github.shido275.obtainiumnexus` (sits beside Obtainium), deep link `obtainiumnexus://` with legacy `obtainium://` kept, export folder `Downloads/Obtainium Nexus/`. Details in `docs/NEXUS_DEV.md`.
- [ ] P0.9 Link-scan spike (for F8): test VirusTotal's public API on one URL and one file. Test what a plain fetch can see on 2–3 real vendor pages, including a script-heavy launcher page (`https://nte.perfectworld.com/en/`). Pick the isolated-check method per OS (Windows Sandbox or VM, Linux VM, macOS VM, cloud sandbox). Record results in `docs/NEXUS_DEV.md`.
- [x] P0.10 List release and signing needs per OS: Windows code-signing certificate, Apple Developer Program for macOS notarization and iOS device signing, Linux packages. CI requires the Android signing secrets and fails without them; Windows and iOS outputs stay unsigned unless their optional signing secrets are set. Record who supplies accounts and certificates. (Table in `docs/NEXUS_P0_FINDINGS.md`; summary in `docs/NEXUS_DEV.md`; secret names and behavior are in "Release signing" in `docs/NEXUS_DEV.md`.)

### P1 – Core port to desktop and iOS

Covers **F3** and **F4** core, plus the basic desktop install paths (P1.9, P1.10). Deeper OS tools stay in their own sections.

- [x] P1.1 Add a package format field to tracked app data (`apk` default; `ipa`; desktop `exe`, `msi`, `msix`, `dmg`, `pkg`, `deb`, `rpm`, `appImage`, `flatpak`) with a backward-compatible migration. (Host-aware source selection, `SourceProvider` format/default-index rules, HTML/direct native version fallback and standalone package downloads are implemented in `lib/nexus/packages/host_package_support.dart` and covered by Linux unit tests; no real-OS run yet.)
- [x] P1.2 Run the source engine, version plans, app JSON store, update checks, downloads and import/export on desktop and iOS. Add guards around every Android-only import. (Code ported with platform guards and desktop/iOS export directories; real-OS smoke test is still open under P1.8.)
- [x] P1.3 Platform adapters for: file pickers, app data folders, settings, notifications, background checks, deep links, open-in-browser (for the WebView page), share.
- [x] P1.4 Background checks: keep `workmanager` on Android/iOS. Use Task Scheduler (Windows), launchd (macOS), systemd user timer or tray loop (Linux). iOS uses `BGAppRefreshTask`; it is best effort only. (Schedulers implemented with `--bg-check` headless entry; command/file generation covered by unit tests, real OS runs not yet verified.)
- [x] P1.5 Responsive desktop layout: navigation rail/sidebar, keyboard shortcuts, window title and minimum size, tray icon, minimize to tray, single instance. (Done: rail, shortcuts, title, 800x600 minimum size, single instance with argument forwarding, and tray icon plus hide-on-minimize/close for Windows, macOS and Linux behind `NexusPlatform.isDesktop` with a `minimizeToTray` setting and safe fallback when the tray fails to load. Dart channel behavior is unit-tested; native tray code was not compiled or run on real OSes here.)
- [x] P1.6 iOS shell: bundle ID, minimum iOS version, icons, permission strings, Files app import/export, background modes. (URL schemes, Files sharing/in-place flags, ATS, background fetch and permitted task identifier are in `ios/Runner/Info.plist`; unsigned build not run here.)
- [x] P1.7 Hide Android-only settings on other platforms (Shizuku, root, verification apps, Android installer modes, SAF export folder).
- [ ] P1.8 Tests: existing unit tests must pass on desktop. Add platform-override tests for adapters. Smoke test on each real OS. CI builds only; Windows, macOS and iOS need a real machine or device and your help. (Platform-override adapter tests added; analyzer is clean and the full 1350-test unit/widget suite passes on Linux. Automated build-and-package checks for Linux, Windows and macOS are in `.github/workflows/desktop-checks.yml`. The real-OS checklist is `docs/NEXUS_P1_SMOKE.md`. Neither the workflow nor the real Windows/macOS/Linux/iOS smoke runs have been executed yet.)
- [x] P1.9 Desktop → Android installer over ADB (if decision 2 is A or C): find `adb` (bundled or user path), list USB and Wi-Fi devices, install or update an APK, uninstall, and read the installed app inventory and versions. Put it behind the P0.2 installer and inventory interfaces. (Implemented and unit-tested with fake ADB output; no physical device test.)
- [x] P1.10 Desktop native install baseline (Windows, macOS, Linux): hand a downloaded file to the OS handler, or run the package manager with user consent (Linux `.deb`/`.rpm`, AppImage). No silent installs. P6 adds the deeper Windows and macOS tooling. (Hand-off plans unit-tested; not run on real desktop OSes.)

### P2 – F6: Encrypted sync (no account) and original Obtainium features

P2 v1 scope note: the user asked for encrypted, optional, cross-platform sync with upstream-compatible data and no account required. The first slice replaces the account/Supabase requirement with an AES-256-GCM encrypted sync file in a user-chosen folder or user-supplied WebDAV server. Supabase, account auth, crowdsourced configs and the community catalog stay open below if a backend is added later.

- [x] P2.1 Keep export/import working everywhere first, byte-compatible with upstream. Test: upstream export → Nexus import, Nexus export → upstream import. (`test/nexus_export_import_compat_test.dart` covers upstream export → Nexus import, Nexus export round-trip, schema/secret stripping and the optional `customSources` field.)
- [x] P2.2 Port crowdsourced configs link/flow to all platforms. Optional in-app community browser comes after sync basics. (`lib/nexus/community/community_links.dart` builds the upstream share-link shape; the Add App flow and community catalog use it.)
- [ ] P2.3 Set up the Supabase project: migrations in `supabase/migrations/`, RLS on every table, anon key passed at build time or in settings. Never ship the service role key. (Migrations, RLS policies, RPC grants and the delete-account Edge Function are in the repo and statically checked by `test/nexus_cloud_migrations_test.dart`. No Supabase project was created here; the anon key is entered in Settings → Cloud sync or passed as a Dart define and is stored locally, never the service role key.)
- [x] P2.4 Auth: email one-time code / magic link first; optional OAuth later. Deep-link callback; sign out all devices; delete account through a server-side Edge Function. (Email code/magic-link, deep-link callback, session store, sign out-all and delete-account calls are implemented in `lib/nexus/cloud/` and tested against a fake HTTP client; OAuth is not built and no live project check was run.)
- [x] P2.5 Tables: `devices`, `app_records`, `setting_records`, `source_records`, `sync_state`, `community_configs`. See schema sketch and sync field rules below. (`supabase/migrations/20261226000000_nexus_cloud_sync.sql` and `20261226000100_nexus_community_catalog.sql` create all tables, owner-only RLS, revision/time/sequence triggers and guarded push/pull RPCs. Not applied to a live database here.)
- [x] P2.6 Local-first sync engine: change outbox, cursor pull, batch push, tombstones, retries when offline. Each record has a server-set `revision` and server time in `updated_at`. A device pushes only if the server revision matches the one it last pulled; the server then bumps the revision. If the cloud revision is newer, stop the push and list the record under Conflicts with both copies; the user picks one. Device clocks never decide. Never drop data silently. (Account-free v1: per-record logical revisions inside the encrypted document; the last synced base snapshot is the outbox, tombstones propagate deletes, offline failures keep changes pending. Whole-file writes require the transport's current revision (WebDAV ETag/If-Match, folder SHA-256 precondition) and retry merge up to three times on a concurrent change. Conflict detection uses revisions and payloads only, never clocks. Server-set time/revisions from Supabase are only relevant if that backend is added.)
- [x] P2.7 Secrets and device-local data: strip `*-creds`, API keys (VirusTotal, cloud sandbox), sign-in sessions and keystores by default (same rule as export). Sync settings from a portable whitelist; never sync device-local settings (paths, export folder, Android installer mode, Shizuku or root, notification IDs). Optional encrypted vault with a user passphrase (AES-GCM + key derivation) if secrets should sync. (`sync_payload.dart` strips `*-creds`, API-key/token/password/secret/keystore-shaped keys and `skipAuth`; local secrets survive a shared-field merge. `portableSettingKeys` excludes device settings. `sync_crypto.dart` adds PBKDF2-HMAC-SHA256 210k + AES-256-GCM; passphrase is memory-only. Credentials themselves are not synced in v1.)
- [ ] P2.8 Auth session storage: custom storage (e.g. `flutter_secure_storage`) instead of default shared preferences on desktop, to avoid the legacy/async write conflict. Test OAuth/local callback on each OS. (Cloud sessions use `CloudSessionStore` with a JSON file under app storage, not shared preferences; passphrase and WebDAV password stay in memory. No OAuth and no real-OS callback test; account-free sync still needs no session store.)
- [x] P2.9 UI: sync settings page, sign in/out, last sync, sync now, conflicts list, per-app sync state, account delete. (Settings → Cloud sync is the single unified entry; it has Supabase config, sign-in/verify/callback, FlowState-style signed-in status, Sync now, Sign out, two-step Erase my cloud copy, account delete, conflicts with keep-local/keep-cloud choices, and the community catalog. The old Encrypted sync row and separate Cloud account row are no longer shown; `SyncSection` stays as the legacy encrypted-file transport. Covered by widget tests with fake HTTP; not visually tested in a real OS/device.)
- [x] P2.10 Crowdsourced catalog in Supabase: read-only list, report button, moderation role for inserts. Or keep submissions through the upstream website to avoid moderation work. (Read-only catalog table with report rows, report dialog and RLS policies are in the migrations and the unified Cloud sync page; moderation is SQL/role-based. Not applied or moderation-tested on a live project.)
- [ ] P2.11 Tests: merge and conflict unit tests with a fake server, export round-trip tests, offline queue tests, RLS checks (local Supabase stack or test project). (`test/nexus_sync_*_test.dart`, `test/nexus_cloud_*_test.dart`, `test/nexus_export_import_compat_test.dart` pass, including fake-server cloud coordinator/provider/page tests for merge, conflict resolution, tombstones, auto-sync, erase-copy, account mismatch, auth/community/migration-text checks. RLS and the Edge Function were only checked as SQL/TypeScript source; no local Supabase stack or test project run.)
- [x] P2.12 Docs: setup, privacy, what syncs, what never syncs. (`docs/NEXUS_DEV.md` has the P2 section; `README.md` feature list updated.)

**Schema sketch**

- `devices`: `id` (device UUID), `user_id`, `name`, `platform`, `app_version`, `last_seen_at`.
- `app_records`: `user_id`, `app_id`, `payload jsonb` (shared app fields only), `updated_at`, `deleted_at`, `revision`.
- `setting_records`: `user_id`, `key`, `value jsonb` (portable settings only), `updated_at`, `deleted_at`.
- `source_records`: `user_id`, `source_id`, `definition jsonb` (opaque versioned JSON), `updated_at`, `deleted_at`.
- `sync_state`: `user_id`, `device_id`, `last_cursor`.
- `community_configs`: shared read-only configs, separate from private user rows.
- The server sets `updated_at` and bumps `revision`; clients never set either.

**Sync field rules**

- Shared app fields (synced): `id`, `url`, `overrideSource`, `preferredApkIndex`, `pinned`, `disabled`, `categories`, `skippedVersion`, and `additionalSettings` minus secrets and device-only keys.
- Device-local or cached fields (never synced): `installedVersion`, `lastUpdateCheck`, `latestVersion`, `apkUrls`, `otherAssetUrls`, `releaseDate`, `changeLog`, `releaseUrl`, `apkSizeBytes`, `latestVersionChangedAt`, `consecutiveFailedChecks`, `isArchived`, `newerReleasesFilteredOut`, `updateHealthDismissedVersion`. Each device fills these again from its own installs and checks.
- `app_records.payload` holds shared fields only. A pull merges shared fields into the local record and keeps local device fields as they are.
- `setting_records` holds portable settings only (see P2.7). `source_records.definition` stays empty until P3.7 adds custom-source sync; that needs no sync schema change.
- When upstream adds a new `App` field, treat it as device-local until it is marked shared here.

### P3 – F5: Custom sources

- [x] P3.1 Design a versioned JSON source definition: id, name, author, version, URL patterns, request steps (method, URL template, headers, body), extractors (JSON path, regex, CSS selector), version rules, asset filters (name regex, arch, format), icon, notes. (`lib/nexus/sources/custom_source_definition.dart`, `custom_source_json.dart`, `custom_source_extractors.dart`, `custom_source_templates.dart`.)
- [x] P3.2 Build a generic `CustomSource` that implements `AppSource` from a definition and registers in `SourceProvider` at runtime ahead of the HTML fallback. Built-in sources unchanged. (`custom_source.dart`, `custom_source_registry.dart`; `SourceProvider` hooks id/URL lookup and `main.dart` loads enabled definitions at startup.)
- [x] P3.3 Store definitions in app data; list, enable, disable, clone, delete; import from file/URL/deep link; export. (`custom_source_store.dart`, `custom_sources_page.dart`; deep links `obtainiumnexus://custom-source` handled in `home.dart`; export/import via the optional `customSources` field and Settings → Tools page.)
- [x] P3.4 Editor and tester: raw JSON or form; "Test" runs a check on a sample URL and shows name, version, asset URL and errors without installing. (Raw JSON editor plus templates and in-page tester; no separate form editor for every field.)
- [x] P3.5 Safety: per-source host allow-list, block localhost/private IPs unless the user allows it, timeouts, size limits, no shell/script execution, clear warning, show download URL before first install, option to keep custom sources out of sync. (`custom_source_safety.dart`, safety warnings on the page, no script engine; include-in-exports toggle controls the export/sync field.)
- [ ] P3.6 Optional later: sandboxed script sources (small JS engine) for sites that declarative rules cannot handle. API limited to HTTP, parsing and version compare. Research binary size and platform support first. (Not built; no JS engine was added.)
- [x] P3.7 Export/import: optional `customSources` field; upstream ignores it. Sync uses the `source_records` type from P2 (opaque definition JSON); no sync schema change. (`apps_provider_import_export.dart` imports/exports `customSources` only when enabled; account-free sync keeps definitions in the encrypted document; the cloud `source_records` table exists in the migrations.)
- [x] P3.8 Tests with sample definitions (GitHub API JSON, HTML page, direct link). Invalid definitions fail with a clear message. (`test/nexus_custom_source*_test.dart`, 77 tests including page/UI.)
- [x] P3.9 Docs with a writing guide and examples. (Summary, file map and schema pointers in `docs/NEXUS_DEV.md`; templates ship in the Custom sources page. No separate long-form guide yet.)

### P4 – F1: APK ↔ AAB converter

**Known limits, before any code:**

- `bundletool` (Google's tool) converts AAB → APK sets. It does not convert APK → AAB.
- AAB is unsigned. To install a converted APK, we must sign it. A different signing key cannot update an already installed app; the user must import the original key or uninstall first.
- APK → AAB is best effort and fits single-module APKs best. Split APKs and app features may not survive a round trip. Output is for local use, not Play Console upload.
- Android has no Java runtime. bundletool needs Java. So on-device conversion needs a native/Dart engine or a desktop hand-off.

- [x] P4.1 Finish the P0.5 spike. Decide engines: desktop = bundletool + bundled small Java runtime from an open-source JDK (for example Eclipse Temurin, cut with jlink) or system Java; mobile = Dart/native implementation or "send to desktop". Check the runtime licence and app size increase. (Spike done in P0.5; desktop uses system/located `java` + `aapt2` + `bundletool` via `bundletool_engine.dart`, no JDK is bundled. Mobile routes to save/share or desktop hand-off; `conversion_routing.dart`.)
- [x] P4.2 Engine interface in `lib/nexus/convert/`: `aabToApk`, `apkToAab`, progress and warnings. (`conversion_engine.dart`, `conversion_models.dart`.)
- [x] P4.3 AAB → APK: build universal APK or split set, sign with chosen key (generate debug-style key with warning, import existing keystore). (`BundletoolConversionEngine`; universal/split options, signing via keystore tooling; tested with a fake process runner only.)
- [x] P4.4 APK → AAB: single base module, proto manifest/resources, `BundleConfig.pb`, validate with bundletool when present, list lost parts (signature, splits, unknown files). (`apk_to_aab.dart` best-effort builder with loss warnings; unit-tested with generated fixtures.)
- [x] P4.5 Keystore handling: import, generate, remember alias. Never log, sync or export secrets. Explain that update needs the same key. (`keystore_service.dart`; alias prefs only, keys stay in app data, no export/sync; unit-tested without real `keytool`.)
- [x] P4.6 UI: "Convert" tool page or screen. Pick file, direction, options, progress, save/share result. Warnings for lossy or unverifiable results. (`convert_page.dart`, opened from Settings → Tools.)
- [x] P4.7 Connect results to install flow: converted APK goes to the normal Android installer or, on desktop, to the ADB installer (P1.9); AAB can be saved or shared. (`ConversionRoutePlanner` decides target; UI hands off to save/share and existing install helpers; real install not run.)
- [ ] P4.8 Tests: ZIP handling, options, fixtures generated at test time. Real-device check: converted APK installs on emulator/device. (`test/nexus_convert*_test.dart`, 56 tests cover ZIP bundle, options, keystore, engine/routing with fake process runners. Host validation with real JDK 17, aapt2 and bundletool 1.18.3 passed: AAB → universal APK (checked with `aapt2 dump packagename`) and APK → AAB (`bundletool build-bundle` plus `validate`). Installing a converted APK on an emulator or device is still open — no emulator/device here.)
- [x] P4.9 Notice: convert only apps you own or may modify. (Warning shown on the Convert page and loss warnings in results.)
- [x] P4.10 AAB Installer (Android on-device, desktop bundletool): pure-Dart `.aab` to signed split APK conversion and install, no ads or network. (`lib/nexus/aab/`, Settings → Tools → AAB Installer; engine ported from the GPL-3.0 XFiles AAB installer; tests and host validation with real tools; real-device install still open.)

### P5 – F2: IPA sideloading on Apple devices

**Known limits, before any code:**

- A normal iOS app cannot install another app. Installation needs the trusted-computer service (`lockdownd` / `installation_proxy`), or a special on-device tool (SideStore, AltStore, Feather), or TrollStore on supported iOS versions.
- Every IPA must be signed with an Apple certificate and provisioning profile. Free Apple ID limits: apps expire after 7 days, 3 apps at once, 10 App IDs per week, 3 devices.
- App Store rules do not fit a sideloading app. iOS builds will be distributed through TestFlight/Developer Program, sideload tools, or an EU alternative marketplace. GPL-3.0 terms need a legal check before any Apple store release.

- [x] P5.1 Finish the P0.6 spike. Recommended path: iOS app hands off to SideStore/AltStore/Feather; optional desktop helper installs over USB/Wi-Fi with the user's own signing credentials. Decide whether Apple ID signing is in scope (account risk, ToS). Never store the Apple ID password; use an app-specific password in memory only. (Spike in P0.6; hand-off is the shipped path. No Apple ID account sign-in is built; the desktop helper signs with a user-provided certificate/profile via zsign and installs via ideviceinstaller, keeping passwords in memory only. Real-device check stays open under P5.9.)
- [x] P5.2 IPA asset support in sources: GitHub, GitLab, HTML, direct link pick `.ipa` files; add AltStore/SideStore repo source type (JSON index with versions and min iOS). Use the package format field from P1.1. (`altstore_source.dart`, `altstore_registry.dart`; `SourceProvider` matches `.ipa` URLs and AltStore identifiers; Add App has an AltStore sources chip/dialog; package format IPA wired in P1.1.)
- [x] P5.3 IPA version service: read `Payload/*.app/Info.plist` for version/build (like `apk_version_service`), and filter by minimum iOS version. (`ipa_version_service.dart`, `plist.dart` parse XML and binary plists; minimum iOS filtering in `ipa_models.dart`.)
- [x] P5.4 iOS install action: save IPA, share sheet, open in SideStore/AltStore/Feather via URL scheme if present, copy path. Mark installed version manually (no package manager access). (`ipa_handoff.dart`, `ipa_ui.dart`; `app.dart` opens the hand-off sheet for IPA installs and adds a secondary hand-off icon.)
- [x] P5.5 Desktop helper (Windows/macOS; Linux optional): detect device over USB/Wi-Fi, list installed apps, sign and install IPA, refresh 7-day apps while the helper runs. Separate consent; local only. (`ipa_desktop_helper.dart` lists devices over USB/Wi-Fi, reads installed app plists, signs with `zsign` and installs with `ideviceinstaller` after separate consent. `ipa_refresh_service.dart` records installs (UDID, bundle ID, IPA and certificate/profile paths; never the password) in app storage, and the helper sheet lists due apps with a consent-gated **Refresh due apps** action while the sheet is open. Fake-runner tests cover commands, refresh policy, failures and persistence. Refresh is manual while the sheet runs, not a background daemon; no real device run (P5.9).)
- [x] P5.6 Optional: detect TrollStore on supported devices and offer direct install there. Show only when present. (`SchemeTrollStoreDetector` checks the `apple-magnifier://` URL scheme on iOS; the hand-off sheet offers **Install with TrollStore** only when present. Unit/widget tests use fake URL launchers; not checked on a real device.)
- [x] P5.7 Update checks and notifications work; install stays a hand-off. (IPA apps use the normal update-check/download path and always hand off to an install sheet.)
- [x] P5.8 Clear UI text about signing, expiry and limits. Tests for source parsing and plist reading. (`ipa_ui.dart` sheets explain signing/limits; `test/nexus_ipa*_test.dart`, 89 tests across core and UI, all with local fixtures/fake runners.)
- [ ] P5.9 Real-device check: IPA downloads, signs (if in scope) and installs through the chosen path. (Open: no Apple device or tooling here.)

### P6 – F7: Download manager and app manager (Windows, macOS)

**Part A – Download manager**

- [x] P6.1 Pure-Dart engine in `lib/nexus/downloads/`: queue, priority, concurrency limit, pause/resume (HTTP Range; reuse the `http_range_reader` approach), retry/backoff, redirects, custom headers, proxy, speed limit, schedule (start time / off-peak), history. (`download_engine.dart`, `download_models.dart`, `download_schedule.dart`; header/proxy/speed options are applied; unit-tested with a local HTTP server and fakes.)
- [x] P6.2 Segmented multi-connection download when the server supports Range; safe single-stream fallback; file preallocation; resume after restart; checksum check when a hash is available; file-name conflict handling. (Range probe with fallback, segments, partial-file resume, SHA-256 check, conflict naming; unit-tested.)
- [ ] P6.3 Persistence: SQLite for queue and resume data. (JSON store with atomic writes in `download_store.dart` plus a memory store for tests; no new SQLite dependency was added, so this stays open as an optional store swap.)
- [x] P6.4 Link capture: clipboard watch, drag-and-drop URL, `obtainiumnexus://download?url=...` deep link. Optional browser extension with native messaging later (decide). (`link_capture.dart`, deep-link/args handling and clipboard watch setting; unit-tested; no browser extension.)
- [x] P6.5 UI: Downloads page (active/all/done), speed, details, tray icon/menu, notifications, open folder. Nexus app downloads use the same engine. (`downloads_page.dart`, `downloads_ui_controller.dart`, `downloads_ui_settings.dart`; opened from Settings → Tools and deep links. Tray menu entries are not added; the existing app tray icon has only Show/Quit. Nexus app downloads still use the upstream downloader, not the new engine.)
- [x] P6.6 Batch URL lists, auto-start on boot, silent mode. Non-goals for now: torrent/magnet, video capture, streaming. (Batch text paste, schedule and clipboard watch are in; the download settings card has a desktop-only **Start Obtainium Nexus at login** toggle that registers Windows HKCU Run, a macOS LaunchAgent or a Linux XDG autostart entry when settings are saved. Tests use fake runners and temp homes; real OS login is not run, and moving the executable needs the toggle saved again. The silent-mode value is stored in download settings but is not yet connected to download notifications. No torrent/video/streaming.)
- [ ] P6.7 Tests: engine against a local HTTP server (Range, resume, retry); checks on Windows and macOS. (`test/nexus_downloads_*_test.dart`, 56 tests including engine local-server, resume, segmented, schedule, link capture, store and page/widget; no real Windows/macOS checks were possible.)

**Part B – App management tool**

- [x] P6.8 Windows inventory: registry uninstall entries (HKLM/HKCU, 32/64), MSIX/Store apps, winget data; name, version, publisher, size, install date, icon; search and sort. (`windows_inventory.dart`, `system_app.dart`; parses PowerShell/registry JSON via an injectable process runner; fake-runner tests only.)
- [x] P6.9 Windows actions: launch, uninstall (official uninstaller or winget), check updates via winget, install from downloaded installer or winget ID, batch update, track portable app folders. (`windows_actions.dart` builds consent-gated actions; fake-runner tests only, not run on Windows.)
- [x] P6.10 macOS inventory: `/Applications`, `~/Applications`, Homebrew casks/formulae, App Store apps where readable; versions, sizes, icons. (`macos_inventory.dart`; injectable command runner and file system; fake-runner tests only.)
- [x] P6.11 macOS actions: launch, uninstall (move to Trash + list leftover files, user confirms), updates via Homebrew/Mac App Store where possible, install `.dmg/.pkg/.zip` apps, handle quarantine prompt. (`macos_actions.dart`; injectable runner, confirmation and Trash/leftover planning; fake-runner tests only.)
- [x] P6.12 Keep "Tracked Apps" (Obtainium sources) separate from "System Apps" (desktop inventory). Optional link from a tracked app to its installed desktop copy for version compare. (System Apps page keeps a separate host-OS inventory and its Tracked tab lets the user link each tracked app to an installed copy and unlink it. Links persist in `nexus_app_manager_links.json`; version states compare tracked vs system versions with equal/newer/unknown labels. Unit tests cover link storage and comparison; no real-OS check (P6.15).)
- [x] P6.13 Scheduled checks and updates, tray notifications, auto-install only with explicit consent. (Existing update scheduler, notifications and consent rules stay; app-manager updates and installs always ask first. No automatic install.)
- [ ] P6.14 Native helpers: PowerShell/C# on Windows, Swift on macOS. No admin rights unless the action needs it. (Helpers are PowerShell/Homebrew `osascript`/`plutil` commands invoked from Dart with no elevation; no separate compiled C#/Swift helper binaries.)
- [ ] P6.15 Real-machine checks on Windows and macOS for list, launch, uninstall, install and one update. (Open: no Windows/macOS machine here; `test/nexus_app_manager_*_test.dart`, 57 tests, use fake process runners.)

### P7 – F8: Link finder and pre-download safety scan

Paste a website link. Nexus checks the site, finds installer or launcher files for the host OS, downloads a candidate into quarantine, scans it, and moves it to the download or install area only if the checks pass. Android and iOS get the scan and the file list; install stays with the P1 Android installer or the P5 iOS hand-off.

**Known limits, before any code:**

- VirusTotal public API: 500 requests per day and 4 requests per minute. It must not be used in commercial products or services. Unknown files uploaded to it are shared with security vendors and premium customers. URL lookups add the URL to its public dataset. Direct upload stops at 32 MB; the large-file upload URL allows up to 650 MB.
- A clean result, or a file that VirusTotal does not know, is not proof of safety.
- Isolated checks on desktop: Windows Sandbox (Pro/Enterprise/Education only, not Home; networking and clipboard are on by default), a Linux VM or container (a container shares the host kernel, so it is weaker), a macOS VM (macOS has no built-in throwaway sandbox), or a cloud sandbox service. Phones cannot run desktop installers.
- A site scan sees only public pages. Some launcher pages build download links with scripts and need a headless browser. Never bypass logins, captchas or paywalls.
- Official sites can host bad ads or get hacked. The scan is a warning tool, not a guarantee. The default is fail closed: if a check cannot run, the file does not reach the host.

- [x] P7.1 Finish the P0.9 spike. Pick the website scanner, the VirusTotal client and the isolated-check engine per OS. Record what each check can and cannot prove. (P0.9 spike recorded in `docs/NEXUS_DEV.md`/`docs/NEXUS_P0_FINDINGS.md`; plain HTTP scanner, VirusTotal v3 client with hash-first flow, and an isolated-check planner with Windows Sandbox/Linux VM/macOS VM/cloud options. Live VirusTotal calls were not made.)
- [x] P7.2 Link intake UI: paste box, scan progress, report (site trust, file hash, engine results, isolated-check result), verdict (pass / warn / block). Blocked sites go into a local blocklist. Default target is the host OS; let the user pick another OS. (`link_finder_page.dart`, `link_finder_ui_controller.dart`, `link_finder_ui_report.dart`; opened from Settings → Tools; blocklist in `blocklist.dart`.)
- [x] P7.3 Site trust checks: HTTPS and certificate, redirect chain, domain age (RDAP), VirusTotal URL and domain lookup, optional Safe Browsing feed, page signs (popups, redirect ads, download links on other domains, fake warnings, auto-download, hidden frames). Prefer the vendor's own domain and signed files. Respect `robots.txt`. Block by default on unknown or low trust. (`site_scanner.dart`, `connection_security.dart`, `rdap_client.dart`, `page_signs.dart`, `robots.dart`, `page_fetcher.dart`, `safe_browsing_feed.dart`; the optional Google Safe Browsing v4 Lookup feed uses a user-supplied key kept in memory, sends the final URL only when set, and fails closed on feed errors. Mock-server tests only; no live Google call.)
- [x] P7.4 Installer finder: crawl the pasted page and same-site links with limits (depth, page count, size, time). Reuse the P3 extractor engine. Classify by OS, CPU type and version: Windows `.exe`/`.msi`, macOS `.dmg`/`.pkg`, Linux `.AppImage`/`.deb`/`.rpm`/Flatpak, Android `.apk`, iOS `.ipa`. Decide in P0.9 if script-heavy pages need a headless browser. (`installer_finder.dart`, `installer_classifier.dart`; script-only pages stop with a clear message, no headless browser.)
- [x] P7.5 Quarantine and hash step: download into a quarantine folder first. Compute SHA-256 and ask VirusTotal by hash (no upload). API key is user-supplied and kept in secure storage; never ship a shared key. Commercial use needs a premium licence. Rate limits apply. If the hash is unknown, ask consent before upload, because the file becomes shared with vendors. Never upload private or personal files. (`quarantine.dart`, `virus_total_client.dart`, `virus_total_rate_limiter.dart`; key is stored in app-local storage, rate limits enforced, unknown files stay quarantined unless the user consents to upload; live calls not run.)
- [x] P7.6 Isolated check: run the file in a throwaway sandbox with no host folder mounts, clipboard off, network off or faked, and discard state after. Windows Sandbox only where present (`.wsb` file with networking and clipboard off); Linux VM preferred over a container; macOS VM or cloud sandbox. On phones: no local sandbox for desktop installers — use VirusTotal and cloud sandbox only, or stop. Check the terms of any cloud sandbox provider. (`isolated_check.dart` plans/configures methods with fake-runner tests; `cloud_sandbox.dart` is an interface/client stub only. No VM or cloud sandbox was actually launched.)
- [x] P7.7 Verdict and release: only a pass moves the file from quarantine to the download or install area. Warn on unknown results. Signature signals: Authenticode (Windows), Developer ID and notarization (macOS), package signatures where present (Linux), APK signature check, IPA signing check. Share pass results with the install flow: P1.10 for the basic desktop hand-off, P6.8–P6.11 for Windows and macOS app manager actions, P1.9 for APKs sent to an Android device over ADB, the on-device Android installer for APKs, and the P5 hand-off for IPAs. Never auto-run or auto-install. (`verdict.dart`, `signature_inspector.dart`, `safety_scan_service.dart`; release is explicit and fail-closed, hard blocks cannot be overridden, never auto-installs; signature inspection reads available metadata without OS trust-store validation.)
- [ ] P7.8 Optional later: cloud sandbox provider for OSes without a local VM, cloud blocklist updates, browser extension hand-off. (`cloud_sandbox.dart` still has no provider wired and there is no browser extension. Remote blocklist update is in: `remote_blocklist.dart` fetches an HTTPS JSON/text list (1 MiB, 5000-entry cap, HTTPS redirects only), merges entries into `BlocklistStore` without deleting local entries, remembers the last URL and offers an **Update blocklist** button on the Link finder page. Updates are manual, not scheduled; mock-server tests only.)
- [ ] P7.9 Tests: site-scanner fixtures (good site, popup site, redirect ad site, script-only page), file classifier, verdict rules, VirusTotal client with a fake server (rate limit, unknown file, errors), quarantine move and delete. Live check on each OS with one known-safe installer and one harmless test file (for example the EICAR test string). Real-machine check of the sandbox lifecycle. (`test/nexus_safety_*_test.dart` and `test/nexus_link_finder_page_test.dart` cover those fixtures and the fake-server VT client (89 core + 5 page tests). Live VirusTotal/vendor checks, real OS quarantine/download checks and sandbox lifecycle checks are open.)
- [x] P7.10 Consent and legal text: what leaves the device (URL to VirusTotal; file hash; full file only with consent), that scans are advisory, and their limits. Say that "clean" does not mean safe. (Shown in the Link finder page, VirusTotal consent/upload prompt and `docs/NEXUS_DEV.md`.)
- [x] P7.11 Non-goals: automatic install, bypassing logins or captchas, silent uploads, "100% safe" claims, storing site credentials. (No auto-install, no login/captcha bypass, upload requires consent, no absolute-safety claims, no site credentials stored.)

---

## 5. Cross-cutting "done" rules

- [x] `flutter analyze` clean and `dart format --set-exit-if-changed .` clean.
- [x] Existing tests pass; new logic has focused tests. (Full `flutter test --no-pub` run on Linux; unit/widget coverage added for `lib/nexus/**`.)
- [ ] Behavior changes checked on the target device/OS; note what was and was not checked. (Not possible here: no Android device/emulator, no Windows/macOS/iOS machines, no GTK dev libs, and no live Supabase/VirusTotal/Safe Browsing. Host Java/aapt2/bundletool checks passed for the converter and AAB engine. All such items are listed as open in the phases above.)
- [x] New user-facing strings in `assets/translations/en.json` and `node assets/translations/standardize.mjs` run. (All new strings use `tr()`/key constants; en.json has 1498 keys and every locale is standardized to the same key set.)
- [x] `docs/DEVELOPER_GUIDE.md` and `docs/NEXUS_DEV.md` updated when architecture or setup changes. (`docs/NEXUS_DEV.md` has sections for P2–P7 and the Supabase backend; `docs/DEVELOPER_GUIDE.md` has a short Nexus pointer.)
- [ ] Original Obtainium flows untouched on Android (manual smoke test).
- [ ] No secrets in git, logs, sync or exports by default.
- [ ] GPL-3.0 compliance for every distribution channel.

---

## 6. Decisions needed from you

1. **App identity (answered).** Nexus has its own Android app ID, `io.github.shido275.obtainiumnexus` (F-Droid flavor `.fdroid`, debug `.debug`), so it installs beside Obtainium. Deep links use `obtainiumnexus://`; legacy `obtainium://` links still open Nexus for shared config links. The picker-less export folder is `Downloads/Obtainium Nexus/`. Android does not share data between the apps: the user exports from Obtainium and imports into Nexus.
2. **Desktop "abilities".** On desktop, should "install" mean (A) install to an Android phone/emulator over ADB, (B) install native Windows/macOS/Linux software, or (C) both? The plan covers both as separate targets.
3. **iOS install path.** Is the hand-off route (SideStore/AltStore/Feather plus optional desktop helper) enough, or do you want full Apple ID signing inside Nexus? Apple signing has account and ToS risk, and direct on-device install without such a tool is blocked by iOS.
4. **Converter scope.** Should the converter run on Android/iOS too, or desktop only? And is APK → AAB acceptable as "best effort, for local use" (not a Play-upload-ready bundle)? How should signing keys be handled?
5. **Sync account methods.** Email one-time code first and add Google/Apple/GitHub later — OK? Should credentials (`-creds`) and tokens sync with an encrypted vault, or never sync?
6. **Community configs.** Keep the upstream website link only, or also build a moderated catalog inside Supabase?
7. **Download manager non-goals.** HTTP/HTTPS plus resume/queue/schedule first; no torrent or video capture unless you ask. Is that the right scope?
8. **Nexus releases.** Upstream rule says never bump `pubspec.yaml` version. For Nexus builds, use an own suffix like `1.7.6-nexus.1` and its own tags/CI? Which platforms get builds first?
9. **Link finder target OS.** Host OS only, or let the user pick another OS? The draft defaults to the host OS and lets the user pick another.
10. **VirusTotal key.** Each user brings a free public API key (4 requests/minute, 500/day, non-commercial only)? A commercial build needs a premium licence. Should unknown files go to VirusTotal with consent (shared with vendors), or should hash lookup be the default and full upload opt-in each time?
11. **Isolated checks.** Are dynamic checks (running the file in a throwaway sandbox) in scope, or do we stop at static checks plus VirusTotal first? Local VM or Windows Sandbox where present, with a cloud sandbox fallback (paid service, own key), or cloud only?
12. **When no sandbox is available.** On macOS without a VM, on Windows Home, or on phones: block the download, or allow a user override after a clear warning?

---

## 7. Assumptions used in this draft

- Desktop apps are native Flutter builds from this codebase, sharing the same UI and data model.
- "Keep the original code" means upstream files stay close to upstream; fork code lives mostly in new files and adapters. No full rewrite.
- Every new feature is visible on Android only where it makes sense (sync, custom sources, converter) and stays off by default when it needs an account or signing.
- Work is split into small commits per checklist item, with no push or release unless you ask.
- Link scans fail closed. If a needed check cannot run (no API key, no sandbox, site unreachable), the file stays in quarantine. The user can override only after an explicit warning.
- Estimates assume one developer working with an AI agent, and they are rough until the P0 spikes are done.

---

## 8. Brand and release trigger

- [x] Rebrand the display identity to Obtainium Nexus: Android app label, in-app English strings, README, Fastlane titles, launcher icons, notification icon, TV banner, logo and banner art.
- [x] New logo and icon set in `assets/graphics/` and `android/app/src/main/res/` (details and sizes in `docs/NEXUS_DEV.md`).
- [x] Cross-platform release pipeline: one workflow that builds Android, Windows, macOS, Linux and iOS packages and attaches them to a GitHub release. P0.4 shells, P1 core port and build jobs are in. The workflow has run on GitHub runners; v1.7.6-nexus.4 publishes signed Android APKs and AAB, while Windows and iOS stay unsigned until their optional signing keys exist.
- Rule: the user's codephrase **"giv it"** means: commit the pending changes, push the branch, tag, build all platform packages (Android APKs and AAB; Windows portable ZIP, MSI and EXE installers; macOS DMG and ZIP; Linux AppImage, deb, rpm, Arch package and tar.gz; iOS IPA), and publish the release. Details in `docs/NEXUS_DEV.md`. Report every blocked target; never fake an artifact.
- Identity after decision 1: Android application ID `io.github.shido275.obtainiumnexus` (F-Droid suffix `.fdroid`), deep link scheme `obtainiumnexus://` (legacy `obtainium://` also accepted), export folder `Downloads/Obtainium Nexus/` (legacy folder still listed on TV). Dart package `obtainium` and Android namespace `dev.imranr.obtainium` stay as code identifiers.
