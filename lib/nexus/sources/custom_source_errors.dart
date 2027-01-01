import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/custom_errors.dart';

class CustomSourceErrorCodes {
  static const String invalidUrl = 'invalidUrl';
  static const String invalidScheme = 'invalidScheme';
  static const String hostNotAllowed = 'hostNotAllowed';
  static const String privateHostBlocked = 'privateHostBlocked';
  static const String tooManyRedirects = 'tooManyRedirects';
  static const String responseTooLarge = 'responseTooLarge';
  static const String timeout = 'timeout';
  static const String networkError = 'networkError';
  static const String httpError = 'httpError';
  static const String extractionFailed = 'extractionFailed';
  static const String versionFailed = 'versionFailed';
  static const String templateVariable = 'templateVariable';
  static const String templateSyntax = 'templateSyntax';
  static const String unexpected = 'unexpected';
}

class CustomSourceDefinitionException extends FormatException {
  CustomSourceDefinitionException(String message, {this.path = ''})
    : super(path.isEmpty ? message : '$path: $message');

  final String path;

  @override
  String toString() =>
      tr('customSourceErrorInvalidDefinitionDetail', args: [message]);
}

class CustomSourceException extends ObtainiumError {
  CustomSourceException(this.errorCode, String message, {super.data = const {}})
    : super(message, code: 'UNKNOWN');

  final String errorCode;

  @override
  String toString() => message;
}

class CustomSourceStoreException implements Exception {
  const CustomSourceStoreException(this.message);

  final String message;

  @override
  String toString() => message;
}
