enum CloudSandboxJobStatus { pending, running, completed, failed }

enum CloudSandboxVerdict { clean, suspicious, malicious, unknown }

class CloudSandboxSubmission {
  final String jobId;
  final String providerId;
  final String sha256;
  final DateTime submittedAt;

  const CloudSandboxSubmission({
    required this.jobId,
    required this.providerId,
    required this.sha256,
    required this.submittedAt,
  });
}

class CloudSandboxResult {
  final CloudSandboxJobStatus status;
  final CloudSandboxVerdict verdict;
  final String? summary;

  const CloudSandboxResult({
    required this.status,
    required this.verdict,
    this.summary,
  });
}

abstract class CloudSandboxProvider {
  String get id;
  bool get requiresConsent;

  Future<CloudSandboxSubmission> submit(
    String filePath, {
    required String sha256,
  });

  Future<CloudSandboxResult> poll(CloudSandboxSubmission submission);

  Future<void> cancel(CloudSandboxSubmission submission);
}

class CloudSandboxNotConfiguredException implements Exception {
  const CloudSandboxNotConfiguredException();

  @override
  String toString() => 'CloudSandboxNotConfiguredException';
}

class UnconfiguredCloudSandboxProvider implements CloudSandboxProvider {
  const UnconfiguredCloudSandboxProvider();

  @override
  String get id => 'unconfigured';

  @override
  bool get requiresConsent => true;

  @override
  Future<CloudSandboxSubmission> submit(
    String filePath, {
    required String sha256,
  }) async {
    throw const CloudSandboxNotConfiguredException();
  }

  @override
  Future<CloudSandboxResult> poll(CloudSandboxSubmission submission) async {
    throw const CloudSandboxNotConfiguredException();
  }

  @override
  Future<void> cancel(CloudSandboxSubmission submission) async {}
}
