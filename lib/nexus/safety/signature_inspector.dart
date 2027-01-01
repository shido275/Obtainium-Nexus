import 'dart:convert';

import 'package:obtainium/nexus/safety/safety_models.dart';

class SignatureCommand {
  final String executable;
  final List<String> arguments;

  const SignatureCommand(this.executable, this.arguments);

  List<String> get argv => [executable, ...arguments];

  @override
  String toString() => argv.map(_displayArg).join(' ');
}

String _displayArg(String arg) =>
    RegExp(r'^[A-Za-z0-9_./:@%+=,-]+$').hasMatch(arg)
    ? arg
    : '"${arg.replaceAll('"', '\\"')}"';

SignatureCommand? signatureCommandFor({
  required TargetOs os,
  required InstallerKind kind,
  required String filePath,
}) {
  switch (kind) {
    case InstallerKind.exe:
    case InstallerKind.msi:
      if (os != TargetOs.windows) return null;
      final escaped = filePath.replaceAll("'", "''");
      final script =
          "Get-AuthenticodeSignature -LiteralPath '$escaped' | ConvertTo-Json -Depth 4";
      return SignatureCommand('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]);
    case InstallerKind.pkg:
      if (os != TargetOs.macos) return null;
      return SignatureCommand('pkgutil', ['--check-signature', filePath]);
    case InstallerKind.dmg:
      if (os != TargetOs.macos) return null;
      return SignatureCommand('spctl', [
        '-a',
        '-vv',
        '-t',
        'open',
        '--',
        filePath,
      ]);
    case InstallerKind.deb:
      if (os != TargetOs.linux) return null;
      return SignatureCommand('dpkg-sig', ['--verify', filePath]);
    case InstallerKind.rpm:
      if (os != TargetOs.linux) return null;
      return SignatureCommand('rpm', ['-K', filePath]);
    case InstallerKind.apk:
      return SignatureCommand('apksigner', [
        'verify',
        '--verbose',
        '--print-certs',
        filePath,
      ]);
    case InstallerKind.appImage:
    case InstallerKind.flatpak:
    case InstallerKind.ipa:
      return null;
  }
}

SignatureSignal parseSignatureOutput({
  required TargetOs os,
  required InstallerKind kind,
  required int exitCode,
  required String stdout,
  String stderr = '',
}) {
  switch (kind) {
    case InstallerKind.exe:
    case InstallerKind.msi:
      return parseAuthenticodeOutput(
        stdout,
        exitCode: exitCode,
        stderr: stderr,
      );
    case InstallerKind.pkg:
      return parsePkgutilOutput(stdout, exitCode: exitCode);
    case InstallerKind.dmg:
      return parseSpctlOutput(stdout, stderr, exitCode: exitCode);
    case InstallerKind.apk:
      return parseApkSignerOutput(stdout, exitCode: exitCode);
    case InstallerKind.ipa:
      return parseIpaCodesignOutput(stdout, exitCode: exitCode);
    case InstallerKind.deb:
      return parseLinuxDebSignatureOutput(stdout, exitCode: exitCode);
    case InstallerKind.rpm:
      return parseLinuxRpmSignatureOutput(stdout, exitCode: exitCode);
    case InstallerKind.appImage:
    case InstallerKind.flatpak:
      return const SignatureSignal(
        kind: SignatureKind.generic,
        status: SignatureStatus.unknown,
        detail: 'no signature command',
      );
  }
}

SignatureSignal parseAuthenticodeOutput(
  String stdout, {
  int exitCode = 0,
  String stderr = '',
}) {
  var text = stdout.trim();
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  if (text.isEmpty) {
    return SignatureSignal(
      kind: SignatureKind.authenticode,
      status: SignatureStatus.unknown,
      detail: stderr.trim().isEmpty
          ? 'emptyOutput(exit $exitCode)'
          : stderr.trim(),
    );
  }
  try {
    final decoded = jsonDecode(text);
    final Map<String, dynamic>? map;
    if (decoded is Map) {
      map = decoded.cast<String, dynamic>();
    } else if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
      map = (decoded.first as Map).cast<String, dynamic>();
    } else {
      map = null;
    }
    if (map == null) {
      return const SignatureSignal(
        kind: SignatureKind.authenticode,
        status: SignatureStatus.unknown,
        detail: 'Malformed PowerShell output',
      );
    }
    final rawStatus = map['Status']?.toString().trim() ?? '';
    final statusLower = rawStatus.toLowerCase();
    final cert = map['SignerCertificate'];
    String? subject;
    if (cert is Map) {
      final raw = cert['Subject'] ?? cert['SubjectName'];
      if (raw is String && raw.trim().isNotEmpty) subject = raw.trim();
    }
    final SignatureStatus status;
    switch (statusLower) {
      case 'valid':
        status = SignatureStatus.valid;
      case 'notsigned':
        status = SignatureStatus.unsigned;
      case 'hashmismatch':
      case 'nottrusted':
      case 'notsupportedfileformat':
      case 'incompatible':
        status = SignatureStatus.invalid;
      default:
        status = SignatureStatus.unknown;
    }
    String? signer = subject;
    if (signer == null && cert is Map && cert['Thumbprint'] is String) {
      signer = cert['Thumbprint'] as String;
    }
    return SignatureSignal(
      kind: SignatureKind.authenticode,
      status: status,
      signer: signer,
      detail: rawStatus.isEmpty ? null : rawStatus,
    );
  } catch (_) {
    return const SignatureSignal(
      kind: SignatureKind.authenticode,
      status: SignatureStatus.unknown,
      detail: 'Malformed PowerShell output',
    );
  }
}

String? _firstStatusLine(String text) {
  final match = RegExp(r'Status:\s*([^\n]+)').firstMatch(text);
  return match?.group(1)?.trim();
}

SignatureSignal parsePkgutilOutput(String output, {int exitCode = 0}) {
  final text = output.replaceAll('\r\n', '\n');
  final lower = text.toLowerCase();
  if (text.trim().isEmpty) {
    return SignatureSignal(
      kind: SignatureKind.pkgutil,
      status: SignatureStatus.unknown,
      detail: 'emptyOutput(exit $exitCode)',
    );
  }
  final signerMatch = RegExp(
    r'Developer ID Installer:\s*([^\n]+)',
  ).firstMatch(text);
  final signer = signerMatch?.group(1)?.trim();
  if (lower.contains('not signed') || lower.contains('no signature')) {
    return const SignatureSignal(
      kind: SignatureKind.pkgutil,
      status: SignatureStatus.unsigned,
      detail: 'not signed',
    );
  }
  if (lower.contains(
    'status: signed by a developer certificate issued by apple',
  )) {
    return SignatureSignal(
      kind: SignatureKind.pkgutil,
      status: SignatureStatus.valid,
      signer: signer ?? _firstStatusLine(text),
      detail: 'signed by Apple-trusted developer certificate',
    );
  }
  if (lower.contains('status: signed by a developer certificate')) {
    return SignatureSignal(
      kind: SignatureKind.pkgutil,
      status: SignatureStatus.valid,
      signer: signer ?? _firstStatusLine(text),
      detail: 'signed',
    );
  }
  if (exitCode != 0) {
    return SignatureSignal(
      kind: SignatureKind.pkgutil,
      status: SignatureStatus.invalid,
      detail: _firstStatusLine(text) ?? 'exit $exitCode',
    );
  }
  return SignatureSignal(
    kind: SignatureKind.pkgutil,
    status: SignatureStatus.unknown,
    detail: _firstStatusLine(text),
  );
}

SignatureSignal parseSpctlOutput(
  String stdout,
  String stderr, {
  required int exitCode,
}) {
  final combined = '$stdout\n$stderr'.replaceAll('\r\n', '\n');
  final lower = combined.toLowerCase();
  final signer = RegExp(
    r'origin=([^\n]+)',
  ).firstMatch(combined)?.group(1)?.trim();
  if (combined.trim().isEmpty) {
    return SignatureSignal(
      kind: SignatureKind.spctl,
      status: SignatureStatus.unknown,
      detail: 'emptyOutput(exit $exitCode)',
    );
  }
  if (lower.contains('rejected')) {
    return SignatureSignal(
      kind: SignatureKind.spctl,
      status: SignatureStatus.invalid,
      signer: signer,
      detail: 'rejected',
    );
  }
  if (lower.contains('accepted')) {
    final source = RegExp(
      r'source=([^\n]+)',
    ).firstMatch(combined)?.group(1)?.trim();
    return SignatureSignal(
      kind: SignatureKind.spctl,
      status: SignatureStatus.valid,
      signer: signer,
      detail: source ?? 'accepted',
    );
  }
  if (exitCode != 0) {
    return SignatureSignal(
      kind: SignatureKind.spctl,
      status: SignatureStatus.invalid,
      signer: signer,
      detail: 'exit $exitCode',
    );
  }
  return SignatureSignal(
    kind: SignatureKind.spctl,
    status: SignatureStatus.unknown,
    signer: signer,
  );
}

SignatureSignal parseApkSignerOutput(String output, {required int exitCode}) {
  final text = output.replaceAll('\r\n', '\n');
  final lower = text.toLowerCase();
  final signer = RegExp(
    r'Signer #1 certificate DN:\s*([^\n]+)',
  ).firstMatch(text)?.group(1)?.trim();
  final digest = RegExp(
    r'Signer #1 certificate SHA-256 digest:\s*([0-9a-fA-F:]+)',
  ).firstMatch(text)?.group(1)?.trim();
  if (exitCode == 0) {
    return SignatureSignal(
      kind: SignatureKind.apkSigner,
      status: SignatureStatus.valid,
      signer: signer,
      detail: digest != null ? 'sha256:$digest' : 'verified',
    );
  }
  if (text.trim().isEmpty) {
    return SignatureSignal(
      kind: SignatureKind.apkSigner,
      status: SignatureStatus.unknown,
      detail: 'exit $exitCode',
    );
  }
  if (lower.contains('does not verify') ||
      lower.contains('failed') ||
      lower.contains('error')) {
    return SignatureSignal(
      kind: SignatureKind.apkSigner,
      status: SignatureStatus.invalid,
      signer: signer,
      detail: 'verification failed',
    );
  }
  return SignatureSignal(
    kind: SignatureKind.apkSigner,
    status: SignatureStatus.invalid,
    signer: signer,
    detail: 'exit $exitCode',
  );
}

SignatureSignal parseIpaCodesignOutput(String output, {required int exitCode}) {
  final text = output.replaceAll('\r\n', '\n');
  final lower = text.toLowerCase();
  if (lower.contains('not signed') || lower.contains('is not signed')) {
    return const SignatureSignal(
      kind: SignatureKind.ipaCodesign,
      status: SignatureStatus.unsigned,
      detail: 'not signed',
    );
  }
  String? signer;
  for (final match in RegExp(
    r'^Authority=(.+)$',
    multiLine: true,
  ).allMatches(text)) {
    signer = match.group(1)?.trim();
    if (signer != null && signer.isNotEmpty) break;
  }
  final team = RegExp(
    r'^TeamIdentifier=(.+)$',
    multiLine: true,
  ).firstMatch(text)?.group(1)?.trim();
  if (exitCode == 0) {
    if (signer != null && signer.isNotEmpty) {
      return SignatureSignal(
        kind: SignatureKind.ipaCodesign,
        status: SignatureStatus.valid,
        signer: signer,
        detail: team != null && team.isNotEmpty ? 'team:$team' : 'signed',
      );
    }
    return SignatureSignal(
      kind: SignatureKind.ipaCodesign,
      status: SignatureStatus.unknown,
      detail: team != null && team.isNotEmpty ? 'team:$team' : 'no signer',
    );
  }
  return SignatureSignal(
    kind: SignatureKind.ipaCodesign,
    status: SignatureStatus.invalid,
    signer: signer,
    detail: 'exit $exitCode',
  );
}

SignatureSignal parseLinuxDebSignatureOutput(
  String output, {
  int exitCode = 0,
}) {
  final text = output.replaceAll('\r\n', '\n');
  final lower = text.toLowerCase();
  final signer = RegExp(
    r'GOOD signature from "([^"]+)"',
  ).firstMatch(text)?.group(1)?.trim();
  if (lower.contains('badsig') || lower.contains('bad signature')) {
    return SignatureSignal(
      kind: SignatureKind.linuxDeb,
      status: SignatureStatus.invalid,
      signer: signer,
      detail: 'bad signature',
    );
  }
  if (lower.contains('no signature') ||
      lower.contains('unsigned') ||
      lower.contains('not signed')) {
    return const SignatureSignal(
      kind: SignatureKind.linuxDeb,
      status: SignatureStatus.unsigned,
      detail: 'not signed',
    );
  }
  if (lower.contains('good signature') || RegExp(r'\bGOOD\b').hasMatch(text)) {
    return SignatureSignal(
      kind: SignatureKind.linuxDeb,
      status: SignatureStatus.valid,
      signer: signer,
      detail: 'good signature',
    );
  }
  if (text.trim().isEmpty) {
    return SignatureSignal(
      kind: SignatureKind.linuxDeb,
      status: SignatureStatus.unknown,
      detail: 'emptyOutput(exit $exitCode)',
    );
  }
  return SignatureSignal(
    kind: SignatureKind.linuxDeb,
    status: SignatureStatus.unknown,
    detail: exitCode == 0 ? null : 'exit $exitCode',
  );
}

SignatureSignal parseLinuxRpmSignatureOutput(
  String output, {
  int exitCode = 0,
}) {
  final text = output.replaceAll('\r\n', '\n');
  final lower = text.toLowerCase();
  final keyId = RegExp(r'[Kk]ey ID ([0-9a-fA-F]+)').firstMatch(text)?.group(1);
  if (lower.contains('not ok')) {
    return const SignatureSignal(
      kind: SignatureKind.linuxRpm,
      status: SignatureStatus.invalid,
      detail: 'not ok',
    );
  }
  if (lower.contains('nokey')) {
    return const SignatureSignal(
      kind: SignatureKind.linuxRpm,
      status: SignatureStatus.unknown,
      detail: 'missing public key',
    );
  }
  if (lower.contains('signatures ok')) {
    return SignatureSignal(
      kind: SignatureKind.linuxRpm,
      status: SignatureStatus.valid,
      signer: keyId == null ? null : 'key:$keyId',
      detail: 'signatures ok',
    );
  }
  if (lower.contains('digests ok')) {
    return const SignatureSignal(
      kind: SignatureKind.linuxRpm,
      status: SignatureStatus.unsigned,
      detail: 'digests ok without signature',
    );
  }
  if (text.trim().isEmpty) {
    return SignatureSignal(
      kind: SignatureKind.linuxRpm,
      status: SignatureStatus.unknown,
      detail: 'emptyOutput(exit $exitCode)',
    );
  }
  return SignatureSignal(
    kind: SignatureKind.linuxRpm,
    status: SignatureStatus.unknown,
    detail: exitCode == 0 ? null : 'exit $exitCode',
  );
}
