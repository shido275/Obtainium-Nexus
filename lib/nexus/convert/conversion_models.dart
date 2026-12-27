const String conversionLegalNoticeKey = 'convertLegalNotice';
const String conversionSameKeyNoticeKey = 'convertSameKeyNotice';

enum ConversionDirection { aabToApk, apkToAab }

enum ApkOutputMode { universal, splitSet }

enum ConversionStage {
  preparing,
  converting,
  signing,
  assembling,
  verifying,
  completed,
}

class ConversionProgress {
  final ConversionStage stage;
  final double fraction;
  final String? detail;

  const ConversionProgress(this.stage, this.fraction, {this.detail});
}

enum ConversionWarningType {
  debugKeyGenerated,
  unsignedOutput,
  apkToAabBestEffort,
  bundleNotValidated,
  signatureDropped,
  splitApksDropped,
  unknownFilesKeptUnderRoot,
  unverifiedSignature,
}

class ConversionWarning {
  final ConversionWarningType type;
  final String? detail;

  const ConversionWarning(this.type, {this.detail});

  @override
  String toString() =>
      'ConversionWarning(${type.name}${detail == null ? '' : ': $detail'})';
}

enum LostPartType { signature, splitApk, appFeature, unknownFile }

class LostPart {
  final LostPartType type;
  final String path;

  const LostPart(this.type, this.path);

  @override
  String toString() => 'LostPart(${type.name}: $path)';
}

class ConversionOutput {
  final String path;
  final int sizeBytes;
  final String? label;

  const ConversionOutput({
    required this.path,
    required this.sizeBytes,
    this.label,
  });
}

class ConversionResult {
  final ConversionDirection direction;
  final List<ConversionOutput> outputs;
  final List<ConversionWarning> warnings;
  final List<LostPart> lostParts;
  final bool signed;
  final bool validated;
  final bool bestEffort;

  const ConversionResult({
    required this.direction,
    required this.outputs,
    this.warnings = const [],
    this.lostParts = const [],
    this.signed = false,
    this.validated = false,
    this.bestEffort = false,
  });
}

class ZipLimits {
  final int maxEntries;
  final int maxEntryBytes;
  final int maxTotalBytes;

  const ZipLimits({
    this.maxEntries = 20000,
    this.maxEntryBytes = 1024 * 1024 * 1024,
    this.maxTotalBytes = 2 * 1024 * 1024 * 1024,
  });
}

class ConversionOptions {
  final ApkOutputMode apkOutputMode;
  final String? outputDirectory;
  final String? outputFileName;
  final bool signApk;
  final bool verifySignedApks;
  final bool validateBundle;
  final bool allowPureDartBundle;
  final ZipLimits zipLimits;

  const ConversionOptions({
    this.apkOutputMode = ApkOutputMode.universal,
    this.outputDirectory,
    this.outputFileName,
    this.signApk = true,
    this.verifySignedApks = true,
    this.validateBundle = true,
    this.allowPureDartBundle = true,
    this.zipLimits = const ZipLimits(),
  });
}

enum ConversionErrorCode {
  inputNotFound,
  unsupportedInput,
  invalidOptions,
  toolNotFound,
  toolFailed,
  invalidArchive,
  unsafeArchivePath,
  archiveTooLarge,
  notProtoApk,
  unsupportedApkSet,
  noOutputProduced,
  verificationFailed,
  validationFailed,
  keystoreInvalid,
}

class ConversionException implements Exception {
  final ConversionErrorCode code;
  final String message;
  final String? detail;

  const ConversionException(this.code, this.message, {this.detail});

  @override
  String toString() =>
      'ConversionException(${code.name}): $message'
      '${detail == null || detail!.isEmpty ? '' : ' ($detail)'}';
}

class ToolNotFoundException extends ConversionException {
  final List<String> missingTools;

  ToolNotFoundException(String message, {required this.missingTools})
    : super(ConversionErrorCode.toolNotFound, message);

  @override
  String toString() =>
      'ToolNotFoundException(missing: ${missingTools.join(', ')})';
}

String redactSecrets(String text, Iterable<String> secrets) {
  var result = text;
  for (final secret in secrets) {
    if (secret.isNotEmpty) {
      result = result.replaceAll(secret, '***');
    }
  }
  return result;
}
