enum AabErrorCode {
  inputNotFound,
  unsupportedInput,
  invalidArchive,
  notAppBundle,
  notAnApp,
  sdkTooNew,
  needsRuntimeSdk,
  noAbiForDevice,
  damagedProtobuf,
  unsupportedQualifier,
  tooManyResources,
  resourcesTooLarge,
  archiveTooLarge,
  outputFailed,
  signingFailed,
  noOutput,
  readFailed,
  conversionFailed,
  unsupportedPlatform,
}

class AabException implements Exception {
  final AabErrorCode code;
  final String detail;

  const AabException(this.code, this.detail);

  @override
  String toString() =>
      'AabException(${code.name})${detail.isEmpty ? '' : ': $detail'}';
}

class AabDeviceProfile {
  final int sdk;
  final List<String> abis;
  final List<String> textureFormats;
  final bool Function(String name, int version)? hasFeature;

  const AabDeviceProfile({
    required this.sdk,
    required this.abis,
    this.textureFormats = const ['etc2', 'etc1', 'paletted'],
    this.hasFeature,
  });
}

class AabModuleSummary {
  final String name;
  final bool isBase;
  final bool isAssetPack;
  final List<String> abis;
  final int? minSdk;

  const AabModuleSummary({
    required this.name,
    required this.isBase,
    required this.isAssetPack,
    required this.abis,
    this.minSdk,
  });
}

class AabInspection {
  final String path;
  final String fileName;
  final int sizeBytes;
  final String packageName;
  final String? versionName;
  final int? versionCode;
  final int? minSdk;
  final int? targetSdk;
  final List<AabModuleSummary> modules;
  final List<String> abis;

  const AabInspection({
    required this.path,
    required this.fileName,
    required this.sizeBytes,
    required this.packageName,
    this.versionName,
    this.versionCode,
    this.minSdk,
    this.targetSdk,
    this.modules = const [],
    this.abis = const [],
  });
}

class AabOutput {
  final String path;
  final String moduleName;
  final int sizeBytes;
  final bool isBase;

  const AabOutput({
    required this.path,
    required this.moduleName,
    required this.sizeBytes,
    required this.isBase,
  });
}

class AabConversionResult {
  final List<AabOutput> outputs;
  final String packageName;

  const AabConversionResult({required this.outputs, required this.packageName});
}

enum AabStage { reading, converting, signing, completed }

typedef AabProgressCallback = void Function(AabStage stage, String? detail);

String aabBaseName(String path) {
  final normalized = path.replaceAll('\\', '/');
  final index = normalized.lastIndexOf('/');
  return index < 0 ? normalized : normalized.substring(index + 1);
}

String aabErrorDetail(AabErrorCode code) => code.name;
