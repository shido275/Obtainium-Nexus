class VirusTotalException implements Exception {
  final String message;

  const VirusTotalException(this.message);

  @override
  String toString() => 'VirusTotalException: $message';
}

class VtRateLimitException extends VirusTotalException {
  final Duration? retryAfter;
  final bool dailyLimit;

  const VtRateLimitException(
    super.message, {
    this.retryAfter,
    this.dailyLimit = false,
  });
}

class VtAuthException extends VirusTotalException {
  final int statusCode;

  const VtAuthException(super.message, {required this.statusCode});
}

class VtApiException extends VirusTotalException {
  final int statusCode;

  const VtApiException(super.message, {required this.statusCode});
}

class VtNetworkException extends VirusTotalException {
  const VtNetworkException(super.message);
}

class VtFileTooLargeException extends VirusTotalException {
  final int sizeBytes;
  final int maxBytes;

  const VtFileTooLargeException(this.sizeBytes, this.maxBytes)
    : super('File is too large for the VirusTotal upload API');
}
