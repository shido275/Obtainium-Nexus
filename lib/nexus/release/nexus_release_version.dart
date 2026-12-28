import 'package:obtainium/utils/string_utils.dart';

final RegExp _nexusReleaseTag = RegExp(
  r'^v?([0-9]+(?:\.[0-9]+)+)-nexus\.[0-9]+$',
  caseSensitive: false,
);
final RegExp _plainReleaseVersion = RegExp(
  r'^v?([0-9]+(?:\.[0-9]+)+)(?:\+[0-9a-z.-]+)?$',
  caseSensitive: false,
);

String? nexusReleaseBaseVersion(String version) =>
    _nexusReleaseTag.firstMatch(version.trim())?.group(1);

String? _releaseBaseVersion(String version) {
  final trimmed = version.trim();
  final nexus = _nexusReleaseTag.firstMatch(trimmed);
  if (nexus != null) return nexus.group(1);
  return _plainReleaseVersion.firstMatch(trimmed)?.group(1);
}

bool nexusReleaseMatchesInstalled({
  required String installed,
  required String remote,
}) {
  final remoteBase = nexusReleaseBaseVersion(remote);
  if (remoteBase == null) return false;
  return _releaseBaseVersion(installed) == remoteBase;
}

bool isNexusSelfApp(String? appId) =>
    appId != null && isObtainiumVariant(appId);

bool nexusSelfReleaseMatchesInstalled({
  required String? appId,
  required String? installed,
  required String? remote,
}) {
  if (installed == null || remote == null || !isNexusSelfApp(appId)) {
    return false;
  }
  return nexusReleaseMatchesInstalled(installed: installed, remote: remote);
}
