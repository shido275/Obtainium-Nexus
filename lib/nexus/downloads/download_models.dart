enum DownloadStatus {
  scheduled,
  queued,
  running,
  paused,
  completed,
  failed,
  canceled,
}

bool isTerminalDownloadStatus(DownloadStatus status) =>
    status == DownloadStatus.completed ||
    status == DownloadStatus.failed ||
    status == DownloadStatus.canceled;

enum DownloadPriority {
  low(0),
  normal(1),
  high(2);

  const DownloadPriority(this.weight);

  final int weight;

  static DownloadPriority fromName(Object? value) {
    if (value is String) {
      for (final priority in values) {
        if (priority.name == value) return priority;
      }
    }
    return DownloadPriority.normal;
  }
}

class DownloadRequest {
  const DownloadRequest({
    required this.url,
    this.fileName,
    this.headers = const {},
    this.sha256,
    this.priority = DownloadPriority.normal,
    this.maxSegments,
    this.maxRetries,
    this.speedLimitBytesPerSecond,
    this.overwriteExisting = false,
    this.proxy,
    this.destinationDirectory,
  });

  final String url;
  final String? fileName;
  final Map<String, String> headers;
  final String? sha256;
  final DownloadPriority priority;
  final int? maxSegments;
  final int? maxRetries;
  final int? speedLimitBytesPerSecond;
  final bool overwriteExisting;
  final String? proxy;
  final String? destinationDirectory;

  Map<String, dynamic> toJson() => {
    'url': url,
    'fileName': fileName,
    'headers': headers,
    'sha256': sha256,
    'priority': priority.name,
    'maxSegments': maxSegments,
    'maxRetries': maxRetries,
    'speedLimitBytesPerSecond': speedLimitBytesPerSecond,
    'overwriteExisting': overwriteExisting,
    'proxy': proxy,
    'destinationDirectory': destinationDirectory,
  };

  factory DownloadRequest.fromJson(Map<String, dynamic> json) {
    final rawHeaders = json['headers'];
    final headers = <String, String>{};
    if (rawHeaders is Map) {
      rawHeaders.forEach((key, value) {
        headers[key.toString()] = value.toString();
      });
    }
    return DownloadRequest(
      url: json['url'] as String? ?? '',
      fileName: json['fileName'] as String?,
      headers: headers,
      sha256: json['sha256'] as String?,
      priority: DownloadPriority.fromName(json['priority']),
      maxSegments: (json['maxSegments'] as num?)?.toInt(),
      maxRetries: (json['maxRetries'] as num?)?.toInt(),
      speedLimitBytesPerSecond: (json['speedLimitBytesPerSecond'] as num?)
          ?.toInt(),
      overwriteExisting: json['overwriteExisting'] == true,
      proxy: json['proxy'] as String?,
      destinationDirectory: json['destinationDirectory'] as String?,
    );
  }
}

class DownloadSegmentProgress {
  const DownloadSegmentProgress({
    required this.index,
    required this.start,
    this.end,
    this.received = 0,
  });

  final int index;
  final int start;
  final int? end;
  final int received;

  int? get length => end == null ? null : end! - start + 1;

  bool get isComplete {
    final capacity = length;
    return capacity != null && received >= capacity;
  }

  DownloadSegmentProgress copyWith({
    int? end,
    int? received,
    bool clearEnd = false,
  }) {
    return DownloadSegmentProgress(
      index: index,
      start: start,
      end: clearEnd ? null : (end ?? this.end),
      received: received ?? this.received,
    );
  }

  Map<String, dynamic> toJson() => {
    'index': index,
    'start': start,
    'end': end,
    'received': received,
  };

  factory DownloadSegmentProgress.fromJson(Map<String, dynamic> json) {
    return DownloadSegmentProgress(
      index: (json['index'] as num?)?.toInt() ?? 0,
      start: (json['start'] as num?)?.toInt() ?? 0,
      end: (json['end'] as num?)?.toInt(),
      received: (json['received'] as num?)?.toInt() ?? 0,
    );
  }
}

const _keepTaskValue = Object();

class DownloadTask {
  const DownloadTask({
    required this.id,
    required this.request,
    required this.status,
    required this.sequence,
    required this.createdAt,
    required this.updatedAt,
    this.destinationPath,
    this.receivedBytes = 0,
    this.totalBytes,
    this.etag,
    this.lastModified,
    this.segments = const [],
    this.attempts = 0,
    this.error,
    this.checksumVerified = false,
    this.completedAt,
    this.speedBytesPerSecond,
  });

  final String id;
  final DownloadRequest request;
  final DownloadStatus status;
  final int sequence;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String? destinationPath;
  final int receivedBytes;
  final int? totalBytes;
  final String? etag;
  final String? lastModified;
  final List<DownloadSegmentProgress> segments;
  final int attempts;
  final String? error;
  final bool checksumVerified;
  final DateTime? completedAt;
  final double? speedBytesPerSecond;

  bool get isTerminal => isTerminalDownloadStatus(status);

  bool get isActive => status == DownloadStatus.running;

  double? get progressFraction {
    final total = totalBytes;
    if (total == null || total <= 0) return null;
    final fraction = receivedBytes / total;
    return fraction < 0 ? 0 : (fraction > 1 ? 1 : fraction);
  }

  DownloadTask copyWith({
    DownloadStatus? status,
    Object? destinationPath = _keepTaskValue,
    int? receivedBytes,
    Object? totalBytes = _keepTaskValue,
    Object? etag = _keepTaskValue,
    Object? lastModified = _keepTaskValue,
    List<DownloadSegmentProgress>? segments,
    int? attempts,
    Object? error = _keepTaskValue,
    bool? checksumVerified,
    Object? completedAt = _keepTaskValue,
    Object? speedBytesPerSecond = _keepTaskValue,
    DateTime? updatedAt,
  }) {
    return DownloadTask(
      id: id,
      request: request,
      status: status ?? this.status,
      sequence: sequence,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      destinationPath: destinationPath == _keepTaskValue
          ? this.destinationPath
          : destinationPath as String?,
      receivedBytes: receivedBytes ?? this.receivedBytes,
      totalBytes: totalBytes == _keepTaskValue
          ? this.totalBytes
          : totalBytes as int?,
      etag: etag == _keepTaskValue ? this.etag : etag as String?,
      lastModified: lastModified == _keepTaskValue
          ? this.lastModified
          : lastModified as String?,
      segments: segments ?? this.segments,
      attempts: attempts ?? this.attempts,
      error: error == _keepTaskValue ? this.error : error as String?,
      checksumVerified: checksumVerified ?? this.checksumVerified,
      completedAt: completedAt == _keepTaskValue
          ? this.completedAt
          : completedAt as DateTime?,
      speedBytesPerSecond: speedBytesPerSecond == _keepTaskValue
          ? this.speedBytesPerSecond
          : speedBytesPerSecond as double?,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'request': request.toJson(),
    'status': status.name,
    'sequence': sequence,
    'createdAt': createdAt.microsecondsSinceEpoch,
    'updatedAt': updatedAt.microsecondsSinceEpoch,
    'destinationPath': destinationPath,
    'receivedBytes': receivedBytes,
    'totalBytes': totalBytes,
    'etag': etag,
    'lastModified': lastModified,
    'segments': segments.map((s) => s.toJson()).toList(),
    'attempts': attempts,
    'error': error,
    'checksumVerified': checksumVerified,
    'completedAt': completedAt?.microsecondsSinceEpoch,
    'speedBytesPerSecond': speedBytesPerSecond,
  };

  factory DownloadTask.fromJson(Map<String, dynamic> json) {
    final rawSegments = json['segments'];
    final segments = rawSegments is List
        ? rawSegments
              .whereType<Map>()
              .map(
                (e) => DownloadSegmentProgress.fromJson(
                  Map<String, dynamic>.from(e),
                ),
              )
              .toList()
        : <DownloadSegmentProgress>[];
    DownloadStatus status = DownloadStatus.queued;
    for (final candidate in DownloadStatus.values) {
      if (candidate.name == json['status']) status = candidate;
    }
    return DownloadTask(
      id: json['id'] as String,
      request: DownloadRequest.fromJson(
        Map<String, dynamic>.from(json['request'] as Map? ?? const {}),
      ),
      status: status,
      sequence: (json['sequence'] as num?)?.toInt() ?? 0,
      createdAt: _dateFromMicros(json['createdAt']) ?? DateTime.now().toUtc(),
      updatedAt: _dateFromMicros(json['updatedAt']) ?? DateTime.now().toUtc(),
      destinationPath: json['destinationPath'] as String?,
      receivedBytes: (json['receivedBytes'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt(),
      etag: json['etag'] as String?,
      lastModified: json['lastModified'] as String?,
      segments: segments,
      attempts: (json['attempts'] as num?)?.toInt() ?? 0,
      error: json['error'] as String?,
      checksumVerified: json['checksumVerified'] == true,
      completedAt: _dateFromMicros(json['completedAt']),
      speedBytesPerSecond: (json['speedBytesPerSecond'] as num?)?.toDouble(),
    );
  }
}

DateTime? _dateFromMicros(Object? value) {
  if (value is num) {
    return DateTime.fromMicrosecondsSinceEpoch(value.toInt(), isUtc: true);
  }
  return null;
}

class DownloadHistoryEntry {
  const DownloadHistoryEntry({
    required this.taskId,
    required this.url,
    required this.fileName,
    required this.status,
    required this.completedAt,
    this.filePath,
    this.totalBytes,
    this.error,
    this.checksumVerified = false,
  });

  final String taskId;
  final String url;
  final String fileName;
  final DownloadStatus status;
  final DateTime completedAt;
  final String? filePath;
  final int? totalBytes;
  final String? error;
  final bool checksumVerified;

  factory DownloadHistoryEntry.fromTask(DownloadTask task, DateTime at) {
    return DownloadHistoryEntry(
      taskId: task.id,
      url: task.request.url,
      fileName: task.destinationPath == null
          ? (task.request.fileName ?? '')
          : baseName(task.destinationPath!),
      status: task.status,
      completedAt: at,
      filePath: task.destinationPath,
      totalBytes: task.totalBytes,
      error: task.error,
      checksumVerified: task.checksumVerified,
    );
  }

  Map<String, dynamic> toJson() => {
    'taskId': taskId,
    'url': url,
    'fileName': fileName,
    'status': status.name,
    'completedAt': completedAt.microsecondsSinceEpoch,
    'filePath': filePath,
    'totalBytes': totalBytes,
    'error': error,
    'checksumVerified': checksumVerified,
  };

  factory DownloadHistoryEntry.fromJson(Map<String, dynamic> json) {
    DownloadStatus status = DownloadStatus.completed;
    for (final candidate in DownloadStatus.values) {
      if (candidate.name == json['status']) status = candidate;
    }
    return DownloadHistoryEntry(
      taskId: json['taskId'] as String? ?? '',
      url: json['url'] as String? ?? '',
      fileName: json['fileName'] as String? ?? '',
      status: status,
      completedAt:
          _dateFromMicros(json['completedAt']) ?? DateTime.now().toUtc(),
      filePath: json['filePath'] as String?,
      totalBytes: (json['totalBytes'] as num?)?.toInt(),
      error: json['error'] as String?,
      checksumVerified: json['checksumVerified'] == true,
    );
  }
}

class DownloadException implements Exception {
  const DownloadException(this.message);

  final String message;

  @override
  String toString() => 'DownloadException: $message';
}

class DownloadHttpException extends DownloadException {
  const DownloadHttpException(super.message, {required this.statusCode});

  final int statusCode;

  @override
  String toString() => 'DownloadHttpException($statusCode): $message';
}

class ChecksumMismatchException extends DownloadException {
  const ChecksumMismatchException(this.expected, this.actual)
    : super('Checksum mismatch: expected $expected but got $actual');

  final String expected;
  final String actual;
}

String baseName(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf('\\');
  final index = slash > backslash ? slash : backslash;
  return index >= 0 ? path.substring(index + 1) : path;
}

String parentPath(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf('\\');
  final index = slash > backslash ? slash : backslash;
  if (index > 0) return path.substring(0, index);
  if (index == 0) return path.substring(0, 1);
  return '.';
}
