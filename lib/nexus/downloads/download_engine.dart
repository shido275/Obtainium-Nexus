import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/downloads/download_models.dart';
import 'package:obtainium/nexus/downloads/download_schedule.dart';
import 'package:obtainium/nexus/downloads/download_store.dart';
import 'package:obtainium/nexus/downloads/link_capture.dart';

class DownloadEngineConfig {
  const DownloadEngineConfig({
    this.maxConcurrent = 2,
    this.defaultSegments = 4,
    this.segmentMinSizeBytes = 256 * 1024,
    this.maxRetries = 2,
    this.retryBaseDelay = const Duration(milliseconds: 500),
    this.retryMaxDelay = const Duration(seconds: 30),
    this.connectTimeout = const Duration(seconds: 15),
    this.responseTimeout = const Duration(seconds: 30),
    this.idleTimeout = const Duration(seconds: 30),
    this.progressEmitInterval = const Duration(milliseconds: 100),
    this.progressPersistInterval = const Duration(milliseconds: 200),
    this.autoStart = true,
    this.maxHistoryEntries = 200,
    this.schedule = DownloadSchedule.disabled,
  });

  final int maxConcurrent;
  final int defaultSegments;
  final int segmentMinSizeBytes;
  final int maxRetries;
  final Duration retryBaseDelay;
  final Duration retryMaxDelay;
  final Duration connectTimeout;
  final Duration responseTimeout;
  final Duration idleTimeout;
  final Duration progressEmitInterval;
  final Duration progressPersistInterval;
  final bool autoStart;
  final int maxHistoryEntries;
  final DownloadSchedule schedule;
}

String? proxySettingFor(String? proxy) {
  final raw = proxy?.trim() ?? '';
  if (raw.isEmpty) return null;
  if (raw.contains('://')) {
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty || uri.scheme != 'http') {
      throw FormatException('Only HTTP proxies are supported: $proxy');
    }
    return 'PROXY ${uri.host}:${uri.hasPort ? uri.port : 80}';
  }
  final parts = raw.split(':');
  if (parts.length != 2 || parts[0].isEmpty) {
    throw FormatException('Invalid proxy address: $proxy');
  }
  final port = int.tryParse(parts[1]);
  if (port == null || port < 1 || port > 65535) {
    throw FormatException('Invalid proxy port: $proxy');
  }
  return 'PROXY ${parts[0]}:$port';
}

String? normalizeSha256(String? value) {
  if (value == null) return null;
  var normalized = value.trim().toLowerCase();
  if (normalized.startsWith('sha256:')) normalized = normalized.substring(7);
  if (normalized.isEmpty) return null;
  if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(normalized)) {
    throw const FormatException('Checksum must be a SHA-256 hex digest');
  }
  return normalized;
}

String sanitizeDownloadFileName(String raw) {
  var cleaned = raw.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_');
  cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
  cleaned = cleaned.replaceFirst(RegExp(r'^\.+'), '');
  if (cleaned.isEmpty) cleaned = 'download';
  if (cleaned.length > 180) {
    final dot = cleaned.lastIndexOf('.');
    if (dot > 0 && cleaned.length - dot <= 16) {
      final extension = cleaned.substring(dot);
      cleaned = cleaned.substring(0, 180 - extension.length) + extension;
    } else {
      cleaned = cleaned.substring(0, 180);
    }
  }
  return cleaned;
}

String fileNameFromUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !isSupportedDownloadScheme(uri.scheme) ||
      uri.host.isEmpty) {
    return 'download';
  }
  final segments = uri.pathSegments
      .where((segment) => segment.trim().isNotEmpty)
      .toList();
  if (segments.isEmpty) return 'download';
  return segments.last;
}

class _ActiveDownload {
  final Completer<void> _abortCompleter = Completer<void>();
  bool canceled = false;
  HttpClient? client;
  late Future<void> future;

  Future<void> get abortFuture => _abortCompleter.future;

  void abort() {
    if (canceled) return;
    canceled = true;
    if (!_abortCompleter.isCompleted) _abortCompleter.complete();
    try {
      client?.close(force: true);
    } catch (_) {}
    client = null;
  }

  Future<bool> waitFor(Future<void> operation) async {
    if (canceled) return false;
    await Future.any<void>([operation, _abortCompleter.future]);
    return !canceled;
  }
}

class _AbortedException implements Exception {
  const _AbortedException();
}

class _RestartDownloadException implements Exception {
  const _RestartDownloadException();
}

class _RetryableException implements Exception {
  const _RetryableException(this.message);

  final String message;

  @override
  String toString() => message;
}

class _HttpStatusException implements Exception {
  const _HttpStatusException(this.statusCode, {this.retryAfter});

  final int statusCode;
  final Duration? retryAfter;

  @override
  String toString() => 'HTTP $statusCode';
}

class _TaskThrottle {
  _TaskThrottle(this.bytesPerSecond, this._delay) : _stopwatch = Stopwatch();

  final int? bytesPerSecond;
  final Future<void> Function(Duration) _delay;
  final Stopwatch _stopwatch;
  int _bytes = 0;
  bool _started = false;

  Future<void> consume(int count, _ActiveDownload handle) async {
    final limit = bytesPerSecond;
    if (limit == null || limit <= 0) return;
    if (!_started) {
      _started = true;
      _stopwatch.start();
    }
    _bytes += count;
    final expectedMicros = (_bytes * Duration.microsecondsPerSecond / limit)
        .round();
    final waitMicros = expectedMicros - _stopwatch.elapsedMicroseconds;
    if (waitMicros > 500) {
      final waited = await handle.waitFor(
        _delay(Duration(microseconds: waitMicros)),
      );
      if (!waited) throw const _AbortedException();
    }
  }
}

class DownloadEngine {
  DownloadEngine({
    required this.store,
    this.defaultDirectory,
    this.config = const DownloadEngineConfig(),
    HttpClient Function()? httpClientFactory,
    Future<void> Function(Duration)? delay,
    DateTime Function()? clock,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new,
       _delay = delay ?? _defaultDelay,
       _now = clock ?? DateTime.now;

  final DownloadStore store;
  final String? defaultDirectory;
  final DownloadEngineConfig config;
  final HttpClient Function() _httpClientFactory;
  final Future<void> Function(Duration) _delay;
  final DateTime Function() _now;

  final Map<String, DownloadTask> _tasks = <String, DownloadTask>{};
  final List<DownloadHistoryEntry> _history = <DownloadHistoryEntry>[];
  final Map<String, _ActiveDownload> _active = <String, _ActiveDownload>{};
  final Set<String> _reservedDestinations = <String>{};
  final Map<String, DateTime> _lastEmitAt = <String, DateTime>{};
  final Map<String, ({int bytes, DateTime time})> _speedSamples =
      <String, ({int bytes, DateTime time})>{};
  final StreamController<DownloadTask> _updates =
      StreamController<DownloadTask>.broadcast();
  final StreamController<String> _removals =
      StreamController<String>.broadcast();

  Future<void>? _initializeFuture;
  Future<void> _saveChain = Future<void>.value();
  Timer? _persistTimer;
  int _sequence = 0;
  bool _started = false;
  bool _disposed = false;

  static Future<void> _defaultDelay(Duration duration) =>
      Future<void>.delayed(duration);

  Stream<DownloadTask> get updates => _updates.stream;

  Stream<String> get removedTaskIds => _removals.stream;

  List<DownloadTask> get tasks {
    final list = _tasks.values.toList()
      ..sort((a, b) => a.sequence.compareTo(b.sequence));
    return List.unmodifiable(list);
  }

  List<DownloadHistoryEntry> get history => List.unmodifiable(_history);

  List<DownloadTask> get activeTasks =>
      tasks.where((task) => task.status == DownloadStatus.running).toList();

  DownloadTask? taskById(String id) => _tasks[id];

  DownloadSettings get settings => DownloadSettings(
    maxConcurrent: config.maxConcurrent,
    defaultSegments: config.defaultSegments,
    schedule: config.schedule,
  );

  Future<void> initialize() => _initializeFuture ??= _doInitialize();

  Future<void> _doInitialize() async {
    DownloadSnapshot snapshot;
    try {
      snapshot = await store.load();
    } catch (e, stack) {
      AppLogger.warn(
        'Failed to load download state',
        error: e,
        stackTrace: stack,
      );
      snapshot = const DownloadSnapshot();
    }
    final now = _now();
    final decision = config.schedule.evaluate(now);
    for (final stored in snapshot.tasks) {
      var task = stored.copyWith(speedBytesPerSecond: null);
      if (task.status == DownloadStatus.running ||
          task.status == DownloadStatus.queued) {
        task = task.copyWith(
          status: decision.allowed
              ? DownloadStatus.queued
              : DownloadStatus.scheduled,
        );
      }
      _tasks[task.id] = task;
      if (task.destinationPath != null && !task.isTerminal) {
        _reservedDestinations.add(task.destinationPath!.toLowerCase());
      }
      _sequence = max(_sequence, task.sequence + 1);
    }
    _history.addAll(snapshot.history);
    _started = config.autoStart;
    if (_started) _pump();
  }

  void start() {
    _started = true;
    _pump();
  }

  void _validateRequest(DownloadRequest request) {
    parseDownloadAddress(request.url);
    final directory = request.destinationDirectory ?? defaultDirectory;
    if (directory == null || directory.trim().isEmpty) {
      throw ArgumentError('A destination directory is required');
    }
    proxySettingFor(request.proxy);
    final maxSegments = request.maxSegments;
    if (maxSegments != null && (maxSegments < 1 || maxSegments > 16)) {
      throw ArgumentError('maxSegments must be between 1 and 16');
    }
    final maxRetries = request.maxRetries;
    if (maxRetries != null && maxRetries < 0) {
      throw ArgumentError('maxRetries cannot be negative');
    }
    final speedLimit = request.speedLimitBytesPerSecond;
    if (speedLimit != null && speedLimit <= 0) {
      throw ArgumentError('speedLimitBytesPerSecond must be positive');
    }
    normalizeSha256(request.sha256);
    for (final entry in request.headers.entries) {
      if (entry.key.trim().isEmpty) {
        throw ArgumentError('Header names cannot be empty');
      }
    }
  }

  String _generateId(DateTime now) =>
      'dl_${now.microsecondsSinceEpoch}_$_sequence';

  Future<DownloadTask> enqueue(DownloadRequest request, {String? id}) async {
    await initialize();
    _validateRequest(request);
    final now = _now();
    final taskId = id ?? _generateId(now);
    if (_tasks.containsKey(taskId)) {
      throw ArgumentError('A download with id $taskId already exists');
    }
    final decision = config.schedule.evaluate(now);
    final task = DownloadTask(
      id: taskId,
      request: request,
      status: decision.allowed
          ? DownloadStatus.queued
          : DownloadStatus.scheduled,
      sequence: _sequence++,
      createdAt: now,
      updatedAt: now,
    );
    _tasks[taskId] = task;
    if (!_updates.isClosed) _updates.add(task);
    _enqueueSave();
    if (decision.allowed) _pump();
    return task;
  }

  Future<List<DownloadTask>> enqueueAll(
    Iterable<DownloadRequest> requests,
  ) async {
    final result = <DownloadTask>[];
    for (final request in requests) {
      result.add(await enqueue(request));
    }
    return result;
  }

  void _pump() {
    if (!_started || _disposed) return;
    while (_active.length < config.maxConcurrent) {
      final next = _nextQueuedTask();
      if (next == null) break;
      _startTask(next);
    }
  }

  DownloadTask? _nextQueuedTask() {
    DownloadTask? best;
    for (final task in _tasks.values) {
      if (task.status != DownloadStatus.queued) continue;
      if (best == null) {
        best = task;
        continue;
      }
      final priority = task.request.priority.weight;
      final bestPriority = best.request.priority.weight;
      if (priority > bestPriority ||
          (priority == bestPriority && task.sequence < best.sequence)) {
        best = task;
      }
    }
    return best;
  }

  void _startTask(DownloadTask task) {
    _updateTask(
      task.copyWith(
        status: DownloadStatus.running,
        error: null,
        speedBytesPerSecond: null,
      ),
      forceEmit: true,
    );
    _speedSamples[task.id] = (bytes: task.receivedBytes, time: _now());
    final handle = _ActiveDownload();
    _active[task.id] = handle;
    final future = _runTask(task.id, handle);
    final wrapped = future.whenComplete(() {
      if (identical(_active[task.id], handle)) _active.remove(task.id);
      if (!_disposed) _pump();
    });
    handle.future = wrapped;
  }

  Future<void> _runTask(String id, _ActiveDownload handle) async {
    var retryAttempt = 0;
    var restarts = 0;
    try {
      while (true) {
        if (handle.canceled || _disposed) return;
        final current = _tasks[id];
        if (current == null || current.status != DownloadStatus.running) return;
        final maxRetries = current.request.maxRetries ?? config.maxRetries;
        _updateTask(current.copyWith(attempts: current.attempts + 1));
        try {
          await _performDownload(id, handle);
          return;
        } on _AbortedException {
          return;
        } on _RestartDownloadException {
          if (handle.canceled || _disposed) return;
          restarts++;
          if (restarts > 3) {
            await _fail(
              id,
              const DownloadException(
                'The server sent unexpected data and the download could not be resumed',
              ),
            );
            return;
          }
          await _resetProgress(id);
          continue;
        } catch (e) {
          if (handle.canceled || _disposed) return;
          final retryable =
              e is _RetryableException ||
              (e is _HttpStatusException && _isRetryableStatus(e.statusCode)) ||
              e is SocketException ||
              e is HttpException ||
              e is TimeoutException;
          if (retryable && retryAttempt < maxRetries) {
            retryAttempt++;
            final wait = _computeBackoff(
              retryAttempt,
              retryAfter: e is _HttpStatusException ? e.retryAfter : null,
            );
            AppLogger.warn(
              'Download $id attempt ${current.attempts + 1} failed; retrying in ${wait.inMilliseconds}ms',
            );
            final continued = await _waitWithAbort(wait, handle);
            if (!continued || handle.canceled) return;
            continue;
          }
          await _fail(id, _toDownloadException(e));
          return;
        }
      }
    } catch (e, stack) {
      AppLogger.error(
        e,
        stackTrace: stack,
        message: 'Unexpected download engine error for $id',
      );
      if (!handle.canceled && !_disposed) {
        await _fail(id, _toDownloadException(e));
      }
    }
  }

  Future<bool> _waitWithAbort(Duration duration, _ActiveDownload handle) async {
    if (handle.canceled) return false;
    if (duration <= Duration.zero) return true;
    await Future.any<void>([_delay(duration), handle.abortFuture]);
    return !handle.canceled;
  }

  Duration _computeBackoff(int retryNumber, {Duration? retryAfter}) {
    final shift = (retryNumber - 1).clamp(0, 10);
    var backoff = Duration(
      milliseconds: config.retryBaseDelay.inMilliseconds * (1 << shift),
    );
    if (backoff > config.retryMaxDelay) backoff = config.retryMaxDelay;
    if (retryAfter != null &&
        retryAfter > backoff &&
        retryAfter <= const Duration(minutes: 5)) {
      backoff = retryAfter;
    }
    return backoff;
  }

  bool _isRetryableStatus(int statusCode) =>
      statusCode == 408 ||
      statusCode == 425 ||
      statusCode == 429 ||
      statusCode >= 500;

  DownloadException _toDownloadException(Object error) {
    if (error is DownloadException) return error;
    if (error is _HttpStatusException) {
      return DownloadHttpException(
        'Server returned HTTP ${error.statusCode}',
        statusCode: error.statusCode,
      );
    }
    if (error is _RetryableException) return DownloadException(error.message);
    if (error is TimeoutException) {
      return const DownloadException('The request timed out');
    }
    if (error is SocketException || error is HttpException) {
      return DownloadException('Network error: $error');
    }
    if (error is FileSystemException) {
      return DownloadException('File error: ${error.message}');
    }
    return DownloadException(error.toString());
  }

  Future<void> _fail(String id, DownloadException error) async {
    final task = _tasks[id];
    if (task == null || task.status != DownloadStatus.running) return;
    final now = _now();
    _updateTask(
      task.copyWith(
        status: DownloadStatus.failed,
        error: error.message,
        speedBytesPerSecond: null,
        completedAt: now,
        updatedAt: now,
      ),
      forceEmit: true,
    );
    _speedSamples.remove(id);
    _recordHistory(_tasks[id]!);
    _enqueueSave();
    AppLogger.warn('Download $id failed: ${error.message}');
  }

  Future<void> _performDownload(String id, _ActiveDownload handle) async {
    var task = _tasks[id]!;
    if (task.destinationPath == null) {
      await _resolveDestinationPath(id);
      task = _tasks[id]!;
    }
    final destination = task.destinationPath!;
    await Directory(parentPath(destination)).create(recursive: true);
    final client = _newClient(task.request, handle);
    final throttle = _TaskThrottle(
      task.request.speedLimitBytesPerSecond,
      _delay,
    );
    try {
      final current = _tasks[id]!;
      if (current.segments.isEmpty) {
        await _startFresh(id, client, handle, throttle);
      } else {
        await _continueExisting(id, client, handle, throttle);
      }
      if (handle.canceled || _disposed) throw const _AbortedException();
      await _finalize(id, handle);
    } finally {
      _closeClient(client);
      final activeClient = handle.client;
      if (activeClient != null && !identical(activeClient, client)) {
        _closeClient(activeClient);
      }
      handle.client = null;
    }
  }

  void _closeClient(HttpClient client) {
    try {
      client.close(force: true);
    } catch (_) {}
  }

  HttpClient _newClient(DownloadRequest request, _ActiveDownload handle) {
    final client = _httpClientFactory();
    client.connectionTimeout = config.connectTimeout;
    final proxy = proxySettingFor(request.proxy);
    if (proxy != null) {
      client.findProxy = (_) => proxy;
    }
    handle.client = client;
    return client;
  }

  Future<HttpClientResponse> _send(
    HttpClient client,
    DownloadRequest request,
    Map<String, String> extraHeaders,
  ) async {
    final httpRequest = await client.getUrl(Uri.parse(request.url));
    httpRequest.followRedirects = true;
    httpRequest.maxRedirects = 5;
    request.headers.forEach((key, value) {
      final lower = key.toLowerCase();
      if (lower == 'range' ||
          lower == 'if-range' ||
          lower == 'accept-encoding') {
        return;
      }
      httpRequest.headers.set(key, value);
    });
    httpRequest.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    extraHeaders.forEach((key, value) => httpRequest.headers.set(key, value));
    try {
      return await httpRequest.close().timeout(config.responseTimeout);
    } on TimeoutException {
      throw const _RetryableException('Timed out waiting for the server');
    }
  }

  Future<void> _discard(HttpClientResponse response) async {
    try {
      final subscription = response.listen(null, onError: (_) {});
      await subscription.cancel();
    } catch (_) {}
  }

  _HttpStatusException _statusException(HttpClientResponse response) {
    return _HttpStatusException(
      response.statusCode,
      retryAfter: _parseRetryAfter(
        response.headers.value(HttpHeaders.retryAfterHeader),
      ),
    );
  }

  Duration? _parseRetryAfter(String? header) {
    if (header == null) return null;
    final trimmed = header.trim();
    final seconds = int.tryParse(trimmed);
    if (seconds != null) {
      return seconds > 0 ? Duration(seconds: seconds) : null;
    }
    try {
      final date = HttpDate.parse(trimmed);
      final delta = date.difference(_now());
      return delta > Duration.zero ? delta : null;
    } catch (_) {
      return null;
    }
  }

  String? _etagOf(HttpClientResponse response) =>
      response.headers.value(HttpHeaders.etagHeader);

  String? _lastModifiedOf(HttpClientResponse response) =>
      response.headers.value(HttpHeaders.lastModifiedHeader);

  ({int start, int end, int? total})? _parseContentRange(String? header) {
    if (header == null) return null;
    final match = RegExp(
      r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
    ).firstMatch(header.trim());
    if (match == null) return null;
    final start = int.tryParse(match.group(1)!);
    final end = int.tryParse(match.group(2)!);
    final total = match.group(3) == '*' ? null : int.tryParse(match.group(3)!);
    if (start == null || end == null || end < start) return null;
    return (start: start, end: end, total: total);
  }

  int? _parseUnsatisfiedRangeTotal(String? header) {
    if (header == null) return null;
    final match = RegExp(r'^bytes\s+\*/(\d+)$').firstMatch(header.trim());
    if (match == null) return null;
    return int.tryParse(match.group(1)!);
  }

  Future<void> _resolveDestinationPath(String id) async {
    final task = _tasks[id]!;
    final directory = task.request.destinationDirectory ?? defaultDirectory!;
    await Directory(directory).create(recursive: true);
    final requestedName = task.request.fileName?.trim();
    final rawName = requestedName != null && requestedName.isNotEmpty
        ? requestedName
        : fileNameFromUrl(task.request.url);
    final safeName = sanitizeDownloadFileName(rawName);
    final separator = directory.contains('\\') && !directory.contains('/')
        ? '\\'
        : '/';
    final trimmedDirectory = directory.endsWith('/') || directory.endsWith('\\')
        ? directory.substring(0, directory.length - 1)
        : directory;
    final overwrite = task.request.overwriteExisting;
    var candidate = '$trimmedDirectory$separator$safeName';
    var counter = 1;
    while (_reservedDestinations.contains(candidate.toLowerCase()) ||
        (!overwrite && await File(candidate).exists())) {
      final dot = safeName.lastIndexOf('.');
      final stem = dot > 0 ? safeName.substring(0, dot) : safeName;
      final extension = dot > 0 ? safeName.substring(dot) : '';
      candidate = '$trimmedDirectory$separator$stem ($counter)$extension';
      counter++;
      if (counter > 10000) {
        throw const DownloadException('Could not find a free file name');
      }
    }
    _reservedDestinations.add(candidate.toLowerCase());
    _updateTask(
      task.copyWith(destinationPath: candidate, updatedAt: _now()),
      forceEmit: true,
      save: true,
    );
  }

  String _partPath(String destinationPath, int index) =>
      '$destinationPath.nexuspart.$index';

  String get _tempFinalSuffix => '.nexustmp';

  Future<void> _deletePartFiles(String destinationPath) async {
    final tempFile = File('$destinationPath$_tempFinalSuffix');
    if (await tempFile.exists()) {
      try {
        await tempFile.delete();
      } catch (_) {}
    }
    for (var i = 0; i < 32; i++) {
      final file = File(_partPath(destinationPath, i));
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
  }

  int _segmentCount(int total, int wanted) {
    if (total <= 0) return 1;
    final maxBySize = total ~/ config.segmentMinSizeBytes;
    var count = min(wanted, maxBySize);
    if (count < 1) count = 1;
    if (count > 16) count = 16;
    return count;
  }

  List<DownloadSegmentProgress> _buildSegments(int total, int count) {
    final base = total ~/ count;
    final remainder = total % count;
    final segments = <DownloadSegmentProgress>[];
    var offset = 0;
    for (var i = 0; i < count; i++) {
      final length = base + (i < remainder ? 1 : 0);
      segments.add(
        DownloadSegmentProgress(
          index: i,
          start: offset,
          end: offset + length - 1,
          received: 0,
        ),
      );
      offset += length;
    }
    return segments;
  }

  void _setFreshPlan(
    String id, {
    required List<DownloadSegmentProgress> segments,
    required int? totalBytes,
    required String? etag,
    required String? lastModified,
  }) {
    final task = _tasks[id]!;
    final received = segments.fold<int>(0, (sum, s) => sum + s.received);
    _updateTask(
      task.copyWith(
        segments: segments,
        totalBytes: totalBytes,
        etag: etag,
        lastModified: lastModified,
        receivedBytes: received,
        error: null,
      ),
      forceEmit: true,
    );
    _persistSoon();
  }

  Future<void> _startFresh(
    String id,
    HttpClient client,
    _ActiveDownload handle,
    _TaskThrottle throttle,
  ) async {
    final task = _tasks[id]!;
    final destination = task.destinationPath!;
    await _deletePartFiles(destination);
    final desired = task.request.maxSegments ?? config.defaultSegments;
    final segmentsWanted = desired < 1 ? 1 : desired;
    if (segmentsWanted > 1) {
      final response = await _send(client, task.request, const {
        'Range': 'bytes=0-',
      });
      final code = response.statusCode;
      final etag = _etagOf(response);
      final lastModified = _lastModifiedOf(response);
      if (code == 200) {
        final total = response.contentLength >= 0
            ? response.contentLength
            : null;
        _setFreshPlan(
          id,
          segments: [
            DownloadSegmentProgress(
              index: 0,
              start: 0,
              end: total != null ? total - 1 : null,
              received: 0,
            ),
          ],
          totalBytes: total,
          etag: etag,
          lastModified: lastModified,
        );
        await _downloadSingle(
          id: id,
          client: client,
          handle: handle,
          throttle: throttle,
          initialResponse: response,
        );
        return;
      }
      if (code != 206) {
        final error = _statusException(response);
        await _discard(response);
        throw error;
      }
      final range = _parseContentRange(
        response.headers.value(HttpHeaders.contentRangeHeader),
      );
      if (range == null || range.start != 0) {
        await _discard(response);
        throw const _RetryableException('Invalid Content-Range header');
      }
      final total = range.total;
      if (total == null) {
        await _discard(response);
        throw const DownloadException(
          'Server sent a partial response without a total size',
        );
      }
      if (total > 0 &&
          segmentsWanted > 1 &&
          total >= config.segmentMinSizeBytes) {
        final count = _segmentCount(total, segmentsWanted);
        if (count > 1) {
          await _discard(response);
          _setFreshPlan(
            id,
            segments: _buildSegments(total, count),
            totalBytes: total,
            etag: etag,
            lastModified: lastModified,
          );
          _closeClient(client);
          final segmentClient = _newClient(task.request, handle);
          await _downloadSegments(
            id: id,
            client: segmentClient,
            handle: handle,
            throttle: throttle,
          );
          return;
        }
      }
      _setFreshPlan(
        id,
        segments: [
          DownloadSegmentProgress(
            index: 0,
            start: 0,
            end: total > 0 ? total - 1 : -1,
            received: 0,
          ),
        ],
        totalBytes: total,
        etag: etag,
        lastModified: lastModified,
      );
      await _downloadSingle(
        id: id,
        client: client,
        handle: handle,
        throttle: throttle,
        initialResponse: response,
      );
      return;
    }
    final response = await _send(client, task.request, const {});
    final code = response.statusCode;
    if (code != 200 && code != 206) {
      final error = _statusException(response);
      await _discard(response);
      throw error;
    }
    int? total;
    if (code == 200) {
      total = response.contentLength >= 0 ? response.contentLength : null;
    } else {
      final range = _parseContentRange(
        response.headers.value(HttpHeaders.contentRangeHeader),
      );
      if (range == null || range.start != 0 || range.total == null) {
        await _discard(response);
        throw const DownloadException('Server sent an invalid range response');
      }
      total = range.total;
    }
    _setFreshPlan(
      id,
      segments: [
        DownloadSegmentProgress(
          index: 0,
          start: 0,
          end: total != null ? (total > 0 ? total - 1 : -1) : null,
          received: 0,
        ),
      ],
      totalBytes: total,
      etag: _etagOf(response),
      lastModified: _lastModifiedOf(response),
    );
    await _downloadSingle(
      id: id,
      client: client,
      handle: handle,
      throttle: throttle,
      initialResponse: response,
    );
  }

  Future<void> _continueExisting(
    String id,
    HttpClient client,
    _ActiveDownload handle,
    _TaskThrottle throttle,
  ) async {
    final task = _tasks[id]!;
    if (task.segments.length == 1) {
      await _downloadSingle(
        id: id,
        client: client,
        handle: handle,
        throttle: throttle,
      );
    } else {
      await _downloadSegments(
        id: id,
        client: client,
        handle: handle,
        throttle: throttle,
      );
    }
  }

  Future<int> _resolveKnownReceived(
    File partFile,
    int persisted,
    int capacity,
  ) async {
    if (!await partFile.exists()) return 0;
    final length = await partFile.length();
    if (length < capacity && persisted > length) return 0;
    if (persisted < 0) return 0;
    if (persisted > capacity) return capacity;
    return persisted;
  }

  Future<int> _resolveUnknownReceived(File partFile) async {
    if (!await partFile.exists()) return 0;
    return await partFile.length();
  }

  Future<void> _downloadSingle({
    required String id,
    required HttpClient client,
    required _ActiveDownload handle,
    required _TaskThrottle throttle,
    HttpClientResponse? initialResponse,
  }) async {
    var pendingResponse = initialResponse;
    while (true) {
      if (handle.canceled || _disposed) {
        if (pendingResponse != null) await _discard(pendingResponse);
        throw const _AbortedException();
      }
      var task = _tasks[id]!;
      if (task.segments.length != 1) {
        if (pendingResponse != null) await _discard(pendingResponse);
        throw const _RestartDownloadException();
      }
      var segment = task.segments[0];
      final destination = task.destinationPath!;
      final partFile = File(_partPath(destination, 0));
      final capacity = segment.length;
      final received = capacity != null
          ? await _resolveKnownReceived(partFile, segment.received, capacity)
          : await _resolveUnknownReceived(partFile);
      if (received != segment.received) {
        final segments = [segment.copyWith(received: received)];
        task = _updateTask(
          task.copyWith(segments: segments, receivedBytes: received),
          forceEmit: true,
        );
        segment = task.segments[0];
        _enqueueSave();
      }
      if (capacity != null && received >= capacity) {
        if (pendingResponse != null) await _discard(pendingResponse);
        return;
      }
      HttpClientResponse response;
      final requestedStart = received;
      if (pendingResponse != null) {
        response = pendingResponse;
        pendingResponse = null;
        if (received != 0) {
          await _discard(response);
          throw const _RestartDownloadException();
        }
      } else {
        final extra = <String, String>{};
        if (received > 0) {
          extra['Range'] = 'bytes=$received-';
          final validator = task.etag ?? task.lastModified;
          if (validator != null && validator.isNotEmpty) {
            extra['If-Range'] = validator;
          }
        }
        response = await _send(client, task.request, extra);
      }
      final code = response.statusCode;
      if (code == 416) {
        final contentRange = response.headers.value(
          HttpHeaders.contentRangeHeader,
        );
        await _discard(response);
        final totalFromHeader = _parseUnsatisfiedRangeTotal(contentRange);
        final knownTotal = _tasks[id]!.totalBytes;
        if (knownTotal != null && received >= knownTotal) {
          final current = _tasks[id]!;
          final seg = current.segments[0];
          _updateTask(
            current.copyWith(
              segments: [seg.copyWith(received: received)],
              receivedBytes: received,
            ),
            forceEmit: true,
          );
          _enqueueSave();
          continue;
        }
        if (totalFromHeader != null && totalFromHeader == received) {
          final current = _tasks[id]!;
          final seg = current.segments[0];
          _updateTask(
            current.copyWith(
              segments: [seg.copyWith(end: received - 1, received: received)],
              receivedBytes: received,
              totalBytes: received,
            ),
            forceEmit: true,
          );
          _enqueueSave();
          continue;
        }
        throw const _RestartDownloadException();
      }
      if (code == 200) {
        if (received > 0) {
          await _discard(response);
          throw const _RestartDownloadException();
        }
        final total = response.contentLength >= 0
            ? response.contentLength
            : null;
        await _consumeSingleResponse(
          id: id,
          response: response,
          handle: handle,
          throttle: throttle,
          startOffset: 0,
          etag: _etagOf(response),
          lastModified: _lastModifiedOf(response),
          totalFromHeaders: total,
        );
      } else if (code == 206) {
        final range = _parseContentRange(
          response.headers.value(HttpHeaders.contentRangeHeader),
        );
        final expectedTotal = _tasks[id]!.totalBytes;
        if (range == null || range.start != requestedStart) {
          await _discard(response);
          throw const _RestartDownloadException();
        }
        if (range.total == null) {
          await _discard(response);
          throw const DownloadException(
            'Server sent a partial response without a total size',
          );
        }
        if (expectedTotal != null && range.total != expectedTotal) {
          await _discard(response);
          throw const _RestartDownloadException();
        }
        await _consumeSingleResponse(
          id: id,
          response: response,
          handle: handle,
          throttle: throttle,
          startOffset: requestedStart,
          etag: _etagOf(response),
          lastModified: _lastModifiedOf(response),
          totalFromHeaders: range.total,
        );
      } else {
        final error = _statusException(response);
        await _discard(response);
        throw error;
      }
      if (handle.canceled || _disposed) throw const _AbortedException();
      final afterSegment = _tasks[id]!.segments[0];
      final afterCapacity = afterSegment.length;
      if (afterCapacity == null) {
        if (afterSegment.received == received && received != 0) {
          throw const _RetryableException('Server returned an empty response');
        }
        return;
      }
      if (afterSegment.received <= received) {
        throw const _RetryableException('Server returned an empty response');
      }
      if (afterSegment.received >= afterCapacity) continue;
    }
  }

  Future<void> _consumeSingleResponse({
    required String id,
    required HttpClientResponse response,
    required _ActiveDownload handle,
    required _TaskThrottle throttle,
    required int startOffset,
    String? etag,
    String? lastModified,
    int? totalFromHeaders,
  }) async {
    final task = _tasks[id]!;
    final destination = task.destinationPath!;
    final partFile = File(_partPath(destination, 0));
    final segment = task.segments[0];
    final raf = await partFile.open(mode: FileMode.append);
    try {
      final newEnd = totalFromHeaders != null
          ? totalFromHeaders - 1
          : segment.end;
      if (newEnd != null) {
        final capacity = newEnd - segment.start + 1;
        final currentLength = await raf.length();
        if (currentLength > capacity && startOffset < capacity) {
          throw const _RestartDownloadException();
        }
        if (currentLength < capacity) await raf.truncate(capacity);
      }
      final updatedSeg = segment.copyWith(
        end: newEnd,
        received: startOffset,
        clearEnd: newEnd == null,
      );
      _updateTask(
        task.copyWith(
          segments: [updatedSeg],
          totalBytes: totalFromHeaders ?? task.totalBytes,
          etag: etag ?? task.etag,
          lastModified: lastModified ?? task.lastModified,
          receivedBytes: updatedSeg.received,
        ),
      );
      final expectedLength = response.contentLength;
      var position = startOffset;
      var written = 0;
      await for (final chunk in response.timeout(config.idleTimeout)) {
        if (handle.canceled || _disposed) throw const _AbortedException();
        if (chunk.isEmpty) continue;
        await raf.setPosition(position);
        await raf.writeFrom(chunk);
        position += chunk.length;
        written += chunk.length;
        final current = _tasks[id]!;
        final seg = current.segments[0];
        final newReceived = position - seg.start;
        final capacity = seg.length;
        if (capacity != null && newReceived > capacity) {
          throw const _RestartDownloadException();
        }
        _updateTask(
          current.copyWith(
            segments: [seg.copyWith(received: newReceived)],
            receivedBytes: newReceived,
          ),
        );
        _persistSoon();
        await throttle.consume(chunk.length, handle);
      }
      if (handle.canceled || _disposed) throw const _AbortedException();
      await raf.flush();
      if (expectedLength >= 0 && written < expectedLength) {
        throw const _RetryableException(
          'Connection closed before response completed',
        );
      }
    } finally {
      await raf.close();
    }
  }

  Future<void> _downloadSegments({
    required String id,
    required HttpClient client,
    required _ActiveDownload handle,
    required _TaskThrottle throttle,
  }) async {
    final task = _tasks[id]!;
    Object? firstError;
    StackTrace? firstStack;
    final futures = <Future<void>>[];
    for (var i = 0; i < task.segments.length; i++) {
      final segmentIndex = i;
      futures.add(
        _downloadSegment(
          id: id,
          segmentIndex: segmentIndex,
          client: client,
          handle: handle,
          throttle: throttle,
        ).catchError((Object error, StackTrace stack) {
          if (firstError == null) {
            firstError = error;
            firstStack = stack;
            if (error is! _AbortedException && !handle.canceled) {
              _closeClient(client);
            }
          }
        }),
      );
    }
    await Future.wait<void>(futures);
    if (firstError != null) {
      Error.throwWithStackTrace(firstError!, firstStack ?? StackTrace.current);
    }
  }

  Future<void> _downloadSegment({
    required String id,
    required int segmentIndex,
    required HttpClient client,
    required _ActiveDownload handle,
    required _TaskThrottle throttle,
  }) async {
    final task = _tasks[id]!;
    final destination = task.destinationPath!;
    final partFile = File(_partPath(destination, segmentIndex));
    var segment = task.segments[segmentIndex];
    final capacity = segment.length!;
    var received = await _resolveKnownReceived(
      partFile,
      segment.received,
      capacity,
    );
    if (received != segment.received) {
      final segments = List<DownloadSegmentProgress>.from(task.segments);
      segments[segmentIndex] = segment.copyWith(received: received);
      _updateTask(
        task.copyWith(
          segments: segments,
          receivedBytes: segments.fold<int>(0, (sum, s) => sum + s.received),
        ),
        forceEmit: true,
      );
      _enqueueSave();
      segment = segments[segmentIndex];
    }
    while (received < capacity) {
      if (handle.canceled || _disposed) throw const _AbortedException();
      final current = _tasks[id]!;
      final currentSegment = current.segments[segmentIndex];
      final cursor = currentSegment.start + received;
      final extra = <String, String>{
        'Range': 'bytes=$cursor-${currentSegment.end}',
      };
      final validator = current.etag ?? current.lastModified;
      if (validator != null && validator.isNotEmpty) {
        extra['If-Range'] = validator;
      }
      final response = await _send(client, current.request, extra);
      final code = response.statusCode;
      if (code == 200 || code == 416) {
        await _discard(response);
        throw const _RestartDownloadException();
      }
      if (code != 206) {
        final error = _statusException(response);
        await _discard(response);
        throw error;
      }
      final range = _parseContentRange(
        response.headers.value(HttpHeaders.contentRangeHeader),
      );
      final expectedTotal = current.totalBytes;
      if (range == null ||
          range.start != cursor ||
          range.end > currentSegment.end! ||
          (expectedTotal != null &&
              range.total != null &&
              range.total != expectedTotal) ||
          range.total == null) {
        await _discard(response);
        throw const _RestartDownloadException();
      }
      await _consumeSegmentResponse(
        id: id,
        segmentIndex: segmentIndex,
        response: response,
        handle: handle,
        throttle: throttle,
        startOffset: cursor,
      );
      final updated = _tasks[id]!.segments[segmentIndex];
      if (updated.received > capacity) {
        throw const _RestartDownloadException();
      }
      if (updated.received <= received) {
        throw const _RetryableException('Server returned an empty response');
      }
      received = updated.received;
    }
  }

  Future<void> _consumeSegmentResponse({
    required String id,
    required int segmentIndex,
    required HttpClientResponse response,
    required _ActiveDownload handle,
    required _TaskThrottle throttle,
    required int startOffset,
  }) async {
    final task = _tasks[id]!;
    final destination = task.destinationPath!;
    final segment = task.segments[segmentIndex];
    final capacity = segment.length!;
    final partFile = File(_partPath(destination, segmentIndex));
    final raf = await partFile.open(mode: FileMode.append);
    try {
      final currentLength = await raf.length();
      if (currentLength > capacity) {
        throw const _RestartDownloadException();
      }
      if (currentLength < capacity) await raf.truncate(capacity);
      final expectedLength = response.contentLength;
      var position = startOffset - segment.start;
      var written = 0;
      await for (final chunk in response.timeout(config.idleTimeout)) {
        if (handle.canceled || _disposed) throw const _AbortedException();
        if (chunk.isEmpty) continue;
        await raf.setPosition(position);
        await raf.writeFrom(chunk);
        position += chunk.length;
        written += chunk.length;
        final current = _tasks[id]!;
        final seg = current.segments[segmentIndex];
        final newReceived = position;
        if (newReceived > capacity) {
          throw const _RestartDownloadException();
        }
        final segments = List<DownloadSegmentProgress>.from(current.segments);
        segments[segmentIndex] = seg.copyWith(received: newReceived);
        _updateTask(
          current.copyWith(
            segments: segments,
            receivedBytes: segments.fold<int>(0, (sum, s) => sum + s.received),
          ),
        );
        _persistSoon();
        await throttle.consume(chunk.length, handle);
      }
      if (handle.canceled || _disposed) throw const _AbortedException();
      await raf.flush();
      if (expectedLength >= 0 && written < expectedLength) {
        throw const _RetryableException(
          'Connection closed before response completed',
        );
      }
    } finally {
      await raf.close();
    }
  }

  Future<void> _resetProgress(String id) async {
    final task = _tasks[id];
    if (task == null) return;
    final destination = task.destinationPath;
    if (destination != null) await _deletePartFiles(destination);
    _updateTask(
      task.copyWith(
        segments: const [],
        receivedBytes: 0,
        totalBytes: null,
        etag: null,
        lastModified: null,
        speedBytesPerSecond: null,
      ),
      forceEmit: true,
    );
    _enqueueSave();
  }

  Future<void> _finalize(String id, _ActiveDownload handle) async {
    if (handle.canceled || _disposed) throw const _AbortedException();
    final task = _tasks[id]!;
    final sourceDestination = task.destinationPath!;
    final segments = task.segments;
    if (segments.isEmpty) {
      throw const DownloadException('Nothing was downloaded');
    }
    for (final segment in segments) {
      if (segment.end != null && segment.received < segment.length!) {
        throw const _RetryableException('Download is incomplete');
      }
    }
    var finalDestination = sourceDestination;
    final existingFinal = await File(finalDestination).exists();
    if (existingFinal && !task.request.overwriteExisting) {
      final directory = parentPath(finalDestination);
      final separator = directory.contains('\\') && !directory.contains('/')
          ? '\\'
          : '/';
      final name = baseName(finalDestination);
      final dot = name.lastIndexOf('.');
      final stem = dot > 0 ? name.substring(0, dot) : name;
      final extension = dot > 0 ? name.substring(dot) : '';
      var counter = 1;
      final trimmedDirectory =
          directory.endsWith('/') || directory.endsWith('\\')
          ? directory.substring(0, directory.length - 1)
          : directory;
      while (true) {
        final candidate =
            '$trimmedDirectory$separator$stem ($counter)$extension';
        if (candidate.toLowerCase() != sourceDestination.toLowerCase() &&
            !_reservedDestinations.contains(candidate.toLowerCase()) &&
            !await File(candidate).exists()) {
          finalDestination = candidate;
          _reservedDestinations.add(candidate.toLowerCase());
          break;
        }
        counter++;
        if (counter > 10000) {
          throw const DownloadException('Could not find a free file name');
        }
      }
    }
    final expectedChecksum = normalizeSha256(task.request.sha256);
    final tempPath = '$finalDestination$_tempFinalSuffix';
    final partFiles = <File>[
      for (var i = 0; i < segments.length; i++)
        File(_partPath(sourceDestination, i)),
    ];
    for (var i = 0; i < partFiles.length; i++) {
      final part = partFiles[i];
      if (!await part.exists()) {
        if (i == 0 && (task.totalBytes == 0 || segments[i].length == 0)) {
          await part.writeAsBytes(const <int>[], flush: true);
        } else {
          throw const _RetryableException('A downloaded part is missing');
        }
      }
    }
    String? actualChecksum;
    try {
      if (partFiles.length == 1) {
        final part = partFiles[0];
        if (expectedChecksum != null) {
          actualChecksum = await _sha256OfFile(part);
          if (actualChecksum != expectedChecksum) {
            throw ChecksumMismatchException(expectedChecksum, actualChecksum);
          }
        }
        if (await File(finalDestination).exists()) {
          await File(finalDestination).delete();
        }
        await part.rename(finalDestination);
      } else {
        final tempFile = File(tempPath);
        if (await tempFile.exists()) await tempFile.delete();
        final sink = tempFile.openWrite();
        try {
          for (final part in partFiles) {
            await sink.addStream(part.openRead());
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        if (expectedChecksum != null) {
          actualChecksum = await _sha256OfFile(tempFile);
          if (actualChecksum != expectedChecksum) {
            throw ChecksumMismatchException(expectedChecksum, actualChecksum);
          }
        }
        if (await File(finalDestination).exists()) {
          await File(finalDestination).delete();
        }
        await tempFile.rename(finalDestination);
      }
    } on ChecksumMismatchException {
      final tempFile = File(tempPath);
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      await _resetProgress(id);
      rethrow;
    } catch (_) {
      final tempFile = File(tempPath);
      if (await tempFile.exists()) {
        try {
          await tempFile.delete();
        } catch (_) {}
      }
      rethrow;
    }
    await _deletePartFiles(sourceDestination);
    _reservedDestinations.remove(sourceDestination.toLowerCase());
    if (handle.canceled || _disposed) throw const _AbortedException();
    final now = _now();
    final totalBytes = task.totalBytes ?? task.receivedBytes;
    final completed = task.copyWith(
      status: DownloadStatus.completed,
      destinationPath: finalDestination,
      totalBytes: totalBytes,
      receivedBytes: totalBytes,
      checksumVerified: expectedChecksum != null,
      error: null,
      speedBytesPerSecond: null,
      completedAt: now,
      updatedAt: now,
    );
    _updateTask(completed, forceEmit: true);
    _speedSamples.remove(id);
    _recordHistory(_tasks[id]!);
    _enqueueSave();
  }

  Future<String> _sha256OfFile(File file) async {
    final digest = await sha256.bind(file.openRead()).first;
    return digest.toString();
  }

  void _recordHistory(DownloadTask task) {
    _history.add(
      DownloadHistoryEntry.fromTask(task, task.completedAt ?? _now()),
    );
    while (_history.length > config.maxHistoryEntries) {
      _history.removeAt(0);
    }
    _enqueueSave();
  }

  Future<void> pause(String id) async {
    await initialize();
    final task = _tasks[id];
    if (task == null || task.status != DownloadStatus.running) return;
    _updateTask(
      task.copyWith(status: DownloadStatus.paused, speedBytesPerSecond: null),
      forceEmit: true,
    );
    final handle = _active[id];
    handle?.abort();
    if (handle != null) {
      try {
        await handle.future;
      } catch (_) {}
    }
    _speedSamples.remove(id);
    await flush();
    if (!_disposed) _pump();
  }

  Future<void> resume(String id) async {
    await initialize();
    final task = _tasks[id];
    if (task == null) return;
    if (task.status != DownloadStatus.paused &&
        task.status != DownloadStatus.failed &&
        task.status != DownloadStatus.scheduled) {
      return;
    }
    final now = _now();
    final decision = config.schedule.evaluate(now);
    final updated = task.copyWith(
      status: decision.allowed
          ? DownloadStatus.queued
          : DownloadStatus.scheduled,
      error: null,
      attempts: 0,
      speedBytesPerSecond: null,
      completedAt: null,
      updatedAt: now,
    );
    _updateTask(updated, forceEmit: true, save: true);
    if (decision.allowed) _pump();
  }

  Future<void> retry(String id) async {
    await initialize();
    var task = _tasks[id];
    if (task == null) return;
    if (task.status != DownloadStatus.failed &&
        task.status != DownloadStatus.canceled) {
      return;
    }
    if (task.status == DownloadStatus.canceled) {
      final destination = task.destinationPath;
      if (destination != null) await _deletePartFiles(destination);
      task = _updateTask(
        task.copyWith(
          segments: const [],
          receivedBytes: 0,
          totalBytes: null,
          etag: null,
          lastModified: null,
        ),
        forceEmit: true,
      );
    }
    final now = _now();
    final decision = config.schedule.evaluate(now);
    final updated = task.copyWith(
      status: decision.allowed
          ? DownloadStatus.queued
          : DownloadStatus.scheduled,
      error: null,
      attempts: 0,
      speedBytesPerSecond: null,
      completedAt: null,
      updatedAt: now,
    );
    _updateTask(updated, forceEmit: true, save: true);
    if (decision.allowed) _pump();
  }

  Future<void> applySchedule({DateTime? now}) async {
    await initialize();
    if (_disposed) return;
    final current = now ?? _now();
    final decision = config.schedule.evaluate(current);
    if (!decision.allowed) return;
    var changed = false;
    for (final entry in _tasks.entries.toList()) {
      if (entry.value.status == DownloadStatus.scheduled) {
        final updated = entry.value.copyWith(
          status: DownloadStatus.queued,
          updatedAt: _now(),
        );
        _tasks[entry.key] = updated;
        if (!_updates.isClosed) _updates.add(updated);
        changed = true;
      }
    }
    if (changed) {
      _enqueueSave();
      _pump();
    }
  }

  Future<void> cancel(String id) async {
    await initialize();
    final task = _tasks[id];
    if (task == null ||
        task.status == DownloadStatus.completed ||
        task.status == DownloadStatus.canceled) {
      return;
    }
    final now = _now();
    final updated = task.copyWith(
      status: DownloadStatus.canceled,
      error: null,
      speedBytesPerSecond: null,
      completedAt: now,
      updatedAt: now,
    );
    _updateTask(updated, forceEmit: true);
    final handle = _active[id];
    handle?.abort();
    if (handle != null) {
      try {
        await handle.future;
      } catch (_) {}
    }
    final destination = _tasks[id]?.destinationPath;
    if (destination != null) await _deletePartFiles(destination);
    final finalTask = _tasks[id];
    if (finalTask != null) {
      _speedSamples.remove(id);
      _recordHistory(finalTask);
    }
    _enqueueSave();
    if (!_disposed) _pump();
  }

  Future<void> remove(String id) async {
    await initialize();
    final task = _tasks[id];
    if (task == null) return;
    final handle = _active[id];
    if (handle != null) {
      handle.abort();
      try {
        await handle.future;
      } catch (_) {}
    }
    final current = _tasks[id] ?? task;
    if (current.status != DownloadStatus.completed) {
      final destination = current.destinationPath;
      if (destination != null) await _deletePartFiles(destination);
    }
    _tasks.remove(id);
    _speedSamples.remove(id);
    _lastEmitAt.remove(id);
    final destination = current.destinationPath;
    if (destination != null) {
      _reservedDestinations.remove(destination.toLowerCase());
    }
    if (!_removals.isClosed) _removals.add(id);
    _enqueueSave();
    if (!_disposed) _pump();
  }

  Future<void> clearFinished() async {
    await initialize();
    final ids = _tasks.values
        .where((task) => task.isTerminal)
        .map((task) => task.id)
        .toList();
    for (final id in ids) {
      await remove(id);
    }
  }

  Future<void> clearHistory() async {
    await initialize();
    _history.clear();
    _enqueueSave();
  }

  Future<void> waitUntilIdle({
    Duration pollInterval = const Duration(milliseconds: 5),
  }) async {
    while (_active.isNotEmpty ||
        _tasks.values.any(
          (task) =>
              task.status == DownloadStatus.queued ||
              task.status == DownloadStatus.running,
        )) {
      await Future<void>.delayed(pollInterval);
    }
  }

  Future<DownloadTask> waitForTerminal(
    String id, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (true) {
      final task = _tasks[id];
      if (task == null) throw DownloadException('Download $id not found');
      if (task.isTerminal) return task;
      if (DateTime.now().isAfter(deadline)) {
        throw TimeoutException('Timed out waiting for download $id');
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  DownloadTask _updateTask(
    DownloadTask task, {
    bool forceEmit = false,
    bool save = false,
  }) {
    var stamped = task.copyWith(updatedAt: _now());
    _tasks[task.id] = stamped;
    final now = _now();
    final last = _lastEmitAt[task.id];
    final shouldEmit =
        forceEmit ||
        stamped.status != DownloadStatus.running ||
        last == null ||
        now.difference(last) >= config.progressEmitInterval;
    if (shouldEmit) {
      final emitted = _withSpeed(stamped);
      _tasks[task.id] = emitted;
      _lastEmitAt[task.id] = now;
      if (!_updates.isClosed) _updates.add(emitted);
      stamped = emitted;
    }
    if (save) _enqueueSave();
    return stamped;
  }

  DownloadTask _withSpeed(DownloadTask task) {
    if (task.status != DownloadStatus.running) {
      return task.copyWith(speedBytesPerSecond: null);
    }
    final now = _now();
    final previous = _speedSamples[task.id];
    _speedSamples[task.id] = (bytes: task.receivedBytes, time: now);
    if (previous == null) return task;
    final elapsedMicros = now.difference(previous.time).inMicroseconds;
    if (elapsedMicros <= 0) return task;
    final delta = task.receivedBytes - previous.bytes;
    if (delta < 0) return task;
    return task.copyWith(
      speedBytesPerSecond:
          delta * Duration.microsecondsPerSecond / elapsedMicros,
    );
  }

  void _enqueueSave() {
    _saveChain = _saveChain.then((_) => _writeSnapshot()).catchError((
      Object error,
      StackTrace stack,
    ) {
      AppLogger.warn(
        'Failed to save download state',
        error: error,
        stackTrace: stack,
      );
    });
  }

  Future<void> _writeSnapshot() {
    final sorted = _tasks.values.toList()
      ..sort((a, b) => a.sequence.compareTo(b.sequence));
    return store.save(
      DownloadSnapshot(
        tasks: List<DownloadTask>.unmodifiable(sorted),
        history: List<DownloadHistoryEntry>.unmodifiable(_history),
      ),
    );
  }

  void _persistSoon() {
    if (_persistTimer != null || _disposed) return;
    _persistTimer = Timer(config.progressPersistInterval, () {
      _persistTimer = null;
      _enqueueSave();
    });
  }

  Future<void> flush() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    _enqueueSave();
    await _saveChain;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _persistTimer?.cancel();
    _persistTimer = null;
    final handles = List<_ActiveDownload>.from(_active.values);
    for (final handle in handles) {
      handle.abort();
    }
    for (final handle in handles) {
      try {
        await handle.future;
      } catch (_) {}
    }
    for (final entry in _tasks.entries.toList()) {
      if (entry.value.status == DownloadStatus.running) {
        _tasks[entry.key] = entry.value.copyWith(
          status: DownloadStatus.queued,
          speedBytesPerSecond: null,
        );
      }
    }
    _enqueueSave();
    await _saveChain;
    if (!_updates.isClosed) await _updates.close();
    if (!_removals.isClosed) await _removals.close();
  }
}
