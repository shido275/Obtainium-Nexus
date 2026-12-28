import 'package:obtainium/utils/string_utils.dart';

final RegExp _nexusReleaseTag = RegExp(
  r'^v?([0-9]+(?:\.[0-9]+)+)-nexus\.([0-9]+)$',
  caseSensitive: false,
);
final RegExp _plainReleaseVersion = RegExp(
  r'^v?([0-9]+(?:\.[0-9]+)+)(?:\+[0-9a-z.-]+)?$',
  caseSensitive: false,
);

typedef NexusReleaseVersion = ({String base, int build});

NexusReleaseVersion? parseNexusReleaseVersion(String version) {
  final match = _nexusReleaseTag.firstMatch(version.trim());
  if (match == null) return null;
  final build = int.tryParse(match.group(2)!);
  if (build == null) return null;
  return (base: match.group(1)!, build: build);
}

String? nexusReleaseBaseVersion(String version) =>
    parseNexusReleaseVersion(version)?.base;

String? nexusComparableBaseVersion(String version) {
  final trimmed = version.trim();
  final nexus = parseNexusReleaseVersion(trimmed);
  if (nexus != null) return nexus.base;
  return _plainReleaseVersion.firstMatch(trimmed)?.group(1);
}

bool isNexusSelfApp(String? appId) =>
    appId != null && isObtainiumVariant(appId);

bool nexusSelfReleaseSameBase({
  required String? appId,
  required String? installed,
  required String? remote,
}) {
  if (installed == null || remote == null || !isNexusSelfApp(appId)) {
    return false;
  }
  final remoteVersion = parseNexusReleaseVersion(remote);
  if (remoteVersion == null) return false;
  return nexusComparableBaseVersion(installed) == remoteVersion.base;
}

bool? nexusSelfReleaseUpdateAvailable({
  required String? appId,
  required String? installed,
  required String? remote,
}) {
  if (installed == null || remote == null || !isNexusSelfApp(appId)) {
    return null;
  }
  final remoteVersion = parseNexusReleaseVersion(remote);
  if (remoteVersion == null) return null;
  final installedVersion = parseNexusReleaseVersion(installed);
  if (installedVersion == null) {
    return nexusComparableBaseVersion(installed) == remoteVersion.base
        ? false
        : null;
  }
  if (installedVersion.base != remoteVersion.base) return null;
  return installedVersion.build < remoteVersion.build;
}
