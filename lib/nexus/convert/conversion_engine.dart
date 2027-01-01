import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/keystore_service.dart';

typedef ConversionProgressCallback = void Function(ConversionProgress progress);

abstract class ConversionEngine {
  bool get supported;

  Future<ConversionResult> aabToApk(
    String inputPath, {
    ConversionOptions options = const ConversionOptions(),
    KeystoreCredentials? keystore,
    ConversionProgressCallback? onProgress,
  });

  Future<ConversionResult> apkToAab(
    String inputPath, {
    ConversionOptions options = const ConversionOptions(),
    ConversionProgressCallback? onProgress,
  });
}
