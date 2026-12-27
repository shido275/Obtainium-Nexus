import 'package:obtainium/nexus/safety/safety_models.dart';

const Map<String, InstallerKind> _extensionKinds = {
  '.exe': InstallerKind.exe,
  '.msi': InstallerKind.msi,
  '.dmg': InstallerKind.dmg,
  '.pkg': InstallerKind.pkg,
  '.appimage': InstallerKind.appImage,
  '.deb': InstallerKind.deb,
  '.rpm': InstallerKind.rpm,
  '.flatpak': InstallerKind.flatpak,
  '.flatpakref': InstallerKind.flatpak,
  '.apk': InstallerKind.apk,
  '.ipa': InstallerKind.ipa,
};

String sanitizeDisplayFileName(String name) {
  var value = name;
  final slash = value.lastIndexOf(RegExp(r'[/\\]'));
  if (slash >= 0) value = value.substring(slash + 1);
  value = value.replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), '_').trim();
  value = value.replaceAll(RegExp(r'^\.+'), '');
  if (value.isEmpty) return 'download.bin';
  if (value.length > 160) value = value.substring(value.length - 160);
  return value;
}

bool sameSiteHosts(String a, String b) {
  String normalize(String host) {
    final lower = host.toLowerCase();
    return lower.startsWith('www.') ? lower.substring(4) : lower;
  }

  return normalize(a) == normalize(b);
}

InstallerArch? detectInstallerArch(String fileName) {
  final lower = fileName.toLowerCase();
  bool has(String token) => RegExp(
    '(^|[^a-z0-9])${RegExp.escape(token)}([^a-z0-9]|\$)',
  ).hasMatch(lower);
  if (has('universal') || has('fat')) return InstallerArch.universal;
  if (has('arm64') || has('aarch64') || has('armv8')) {
    return InstallerArch.arm64;
  }
  if (has('x64') ||
      has('x86_64') ||
      has('x86-64') ||
      has('amd64') ||
      has('win64')) {
    return InstallerArch.x64;
  }
  if (has('armv7') || has('armhf') || has('armeabi') || has('arm32')) {
    return InstallerArch.arm;
  }
  if (has('x86') || has('i386') || has('i686') || has('win32') || has('x32')) {
    return InstallerArch.x86;
  }
  return null;
}

String? detectInstallerVersion(String fileName) {
  final match = RegExp(r'[vV]?(\d+\.\d+(?:\.\d+){0,2})').firstMatch(fileName);
  return match?.group(1);
}

InstallerCandidate? classifyInstallerUrl(
  String url, {
  Uri? sourcePageUrl,
  bool fromScript = false,
}) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty) {
    return null;
  }
  final segments = uri.pathSegments.where((segment) => segment.isNotEmpty);
  if (segments.isEmpty) return null;
  final rawName = Uri.decodeComponent(segments.last);
  final lower = rawName.toLowerCase();
  InstallerKind? kind;
  for (final entry in _extensionKinds.entries) {
    if (lower.endsWith(entry.key)) {
      kind = entry.value;
      break;
    }
  }
  if (kind == null) return null;
  final fileName = sanitizeDisplayFileName(rawName);
  return InstallerCandidate(
    url: uri.removeFragment(),
    fileName: fileName,
    kind: kind,
    targetOs: kind.targetOs,
    arch: detectInstallerArch(fileName),
    version: detectInstallerVersion(fileName),
    sourcePageUrl: sourcePageUrl,
    crossSite:
        sourcePageUrl != null && !sameSiteHosts(sourcePageUrl.host, uri.host),
    fromScript: fromScript,
  );
}

bool isInstallerUrl(String url) => classifyInstallerUrl(url) != null;
