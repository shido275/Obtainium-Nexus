import 'package:http/http.dart' as http;
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/nexus/sources/custom_source.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_safety.dart';

class CustomSourceTestResult {
  const CustomSourceTestResult({
    required this.ok,
    this.version,
    this.appName,
    this.author,
    this.assets = const [],
    this.releaseDate,
    this.changeLog,
    this.releaseUrl,
    this.errorCode,
    this.errorMessage,
  });

  final bool ok;
  final String? version;
  final String? appName;
  final String? author;
  final List<CustomAssetCandidate> assets;
  final DateTime? releaseDate;
  final String? changeLog;
  final String? releaseUrl;
  final String? errorCode;
  final String? errorMessage;
}

Future<CustomSourceTestResult> testCustomSourceDefinition(
  CustomSourceDefinition definition,
  String sampleUrl, {
  http.Client? client,
  CustomSourceSafetyPolicy policy = const CustomSourceSafetyPolicy(),
  bool allowPrivateHostsOverride = false,
}) async {
  try {
    final source = CustomSource(
      definition,
      client: client,
      policy: policy,
      allowPrivateHostsOverride: allowPrivateHostsOverride,
    );
    final standardUrl = source.standardizeUrl(sampleUrl);
    final details = await source.getLatestAPKDetails(standardUrl, const {});
    return CustomSourceTestResult(
      ok: true,
      version: details.version,
      appName: details.names.name,
      author: details.names.author,
      assets: details.apkUrls
          .map(
            (entry) => CustomAssetCandidate(url: entry.value, name: entry.key),
          )
          .toList(),
      releaseDate: details.releaseDate,
      changeLog: details.changeLog,
      releaseUrl: details.releaseUrl,
    );
  } on ObtainiumError catch (e) {
    return CustomSourceTestResult(
      ok: false,
      errorCode: e is CustomSourceException ? e.errorCode : e.code,
      errorMessage: _safeErrorMessage(e),
    );
  } catch (e) {
    return CustomSourceTestResult(
      ok: false,
      errorCode: CustomSourceErrorCodes.unexpected,
      errorMessage: e.toString(),
    );
  }
}

String _safeErrorMessage(ObtainiumError error) {
  if (error is CustomSourceException) return error.message;
  switch (error.code) {
    case 'INVALID_URL':
    case 'UNSUPPORTED_URL':
      return 'The sample URL does not match the source URL patterns';
    case 'NO_APK':
      return 'No asset matched the asset filters';
    case 'NO_VERSION':
      return 'No version matched the version rule';
    case 'NO_RELEASE_DATE':
      return 'No release date was found';
    default:
      return error.message;
  }
}
