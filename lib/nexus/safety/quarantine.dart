import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/safety/installer_classifier.dart'
    show sanitizeDisplayFileName;
import 'package:obtainium/nexus/safety/page_fetcher.dart' show safetyUserAgent;
import 'package:obtainium/nexus/safety/safety_models.dart';

enum QuarantineErrorKind {
  invalidUrl,
  network,
  timeout,
  httpStatus,
  tooLarge,
  emptyFile,
  writeFailed,
  notInQuarantine,
  releaseFailed,
}

class QuarantineException implements Exception {
  final QuarantineErrorKind kind;
  final String message;
  final int? statusCode;

  const QuarantineException(this.kind, this.message, {this.statusCode});

  @override
  String toString() => 'QuarantineException(${kind.name}): $message';
}

class QuarantinedFile {
  final String path;
  final String fileName;
  final String sha256;
  final int sizeBytes;
  final String sourceUrl;
  final DateTime downloadedAt;

  const QuarantinedFile({
    required this.path,
    required this.fileName,
    required this.sha256,
    required this.sizeBytes,
    required this.sourceUrl,
    required this.downloadedAt,
  });
}

class QuarantineService {
  QuarantineService({
    required this.directory,
    http.Client? client,
    this.maxBytes = 650 * 1024 * 1024,
    this.timeout = const Duration(minutes: 10),
    this.userAgent = safetyUserAgent,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final Directory directory;
  final http.Client _client;
  final bool _ownsClient;
  final int maxBytes;
  final Duration timeout;
  final String userAgent;

  Future<QuarantinedFile> download(
    InstallerCandidate candidate, {
    void Function(int received, int? total)? onProgress,
  }) {
    return downloadUrl(
      candidate.url.toString(),
      fileName: candidate.fileName,
      onProgress: onProgress,
    );
  }

  Future<QuarantinedFile> downloadUrl(
    String url, {
    String? fileName,
    void Function(int received, int? total)? onProgress,
    Map<String, String>? headers,
  }) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw QuarantineException(
        QuarantineErrorKind.invalidUrl,
        tr('safetyErrorInvalidDownloadUrl'),
      );
    }
    await directory.create(recursive: true);
    final tempName =
        '.part-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 32)}';
    final temp = File('${directory.path}${Platform.pathSeparator}$tempName');
    final request = http.Request('GET', uri)..followRedirects = true;
    request.headers.addAll({
      'user-agent': userAgent,
      'accept': '*/*',
      'accept-encoding': 'identity',
      ...?headers,
    });
    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(timeout);
    } on TimeoutException {
      throw QuarantineException(
        QuarantineErrorKind.timeout,
        tr('safetyErrorDownloadTimeout'),
      );
    } catch (e) {
      throw QuarantineException(
        QuarantineErrorKind.network,
        tr('safetyErrorDownloadFailed', args: ['$e']),
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await _discard(response);
      throw QuarantineException(
        QuarantineErrorKind.httpStatus,
        tr('safetyErrorHttpStatusReturned', args: ['${response.statusCode}']),
        statusCode: response.statusCode,
      );
    }
    final declaredTotal =
        response.contentLength ??
        int.tryParse(response.headers['content-length'] ?? '');
    if (declaredTotal != null && declaredTotal > maxBytes) {
      await _discard(response);
      throw QuarantineException(
        QuarantineErrorKind.tooLarge,
        tr('safetyErrorFileTooLarge'),
        statusCode: response.statusCode,
      );
    }
    final sink = temp.openWrite();
    final digestSink = _DigestSink();
    final hashInput = sha256.startChunkedConversion(digestSink);
    var received = 0;
    var closed = false;
    Future<void> closeSink() async {
      if (closed) return;
      closed = true;
      try {
        await sink.close();
      } catch (_) {}
    }

    try {
      await for (final chunk in response.stream.timeout(timeout)) {
        received += chunk.length;
        if (received > maxBytes) {
          throw QuarantineException(
            QuarantineErrorKind.tooLarge,
            tr('safetyErrorFileTooLarge'),
            statusCode: response.statusCode,
          );
        }
        sink.add(chunk);
        hashInput.add(chunk);
        onProgress?.call(received, declaredTotal);
      }
      await sink.flush();
      await sink.close();
      closed = true;
      hashInput.close();
    } on TimeoutException {
      await closeSink();
      await _deleteIfExists(temp);
      throw QuarantineException(
        QuarantineErrorKind.timeout,
        tr('safetyErrorDownloadTimeout'),
      );
    } on QuarantineException {
      await closeSink();
      await _deleteIfExists(temp);
      rethrow;
    } catch (e) {
      await closeSink();
      await _deleteIfExists(temp);
      throw QuarantineException(
        QuarantineErrorKind.network,
        tr('safetyErrorDownloadFailed', args: ['$e']),
      );
    }
    if (received == 0) {
      await _deleteIfExists(temp);
      throw QuarantineException(
        QuarantineErrorKind.emptyFile,
        tr('safetyErrorEmptyFile'),
      );
    }
    final digest = digestSink.value;
    if (digest == null) {
      await _deleteIfExists(temp);
      throw QuarantineException(
        QuarantineErrorKind.writeFailed,
        tr('safetyErrorHashDownloadedFailed'),
      );
    }
    final rawName =
        fileName ??
        (uri.pathSegments.isNotEmpty
            ? Uri.decodeComponent(uri.pathSegments.last)
            : '');
    final target = _uniqueFile(directory, rawName);
    try {
      await temp.rename(target.path);
    } catch (_) {
      try {
        await temp.copy(target.path);
        await _deleteIfExists(temp);
      } catch (e) {
        await _deleteIfExists(temp);
        throw QuarantineException(
          QuarantineErrorKind.writeFailed,
          tr('safetyErrorSaveDownloadedFailed', args: ['$e']),
        );
      }
    }
    return QuarantinedFile(
      path: target.path,
      fileName: _baseName(target.path),
      sha256: digest.toString(),
      sizeBytes: received,
      sourceUrl: uri.toString(),
      downloadedAt: DateTime.now().toUtc(),
    );
  }

  Future<String> sha256File(File file) async {
    final output = _DigestSink();
    final input = sha256.startChunkedConversion(output);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    final digest = output.value;
    if (digest == null) {
      throw QuarantineException(
        QuarantineErrorKind.writeFailed,
        tr('safetyErrorHashFileFailed'),
      );
    }
    return digest.toString();
  }

  Future<File> release(
    QuarantinedFile file,
    Directory destination, {
    bool overwrite = false,
  }) async {
    final source = File(_securePath(File(file.path)));
    if (!await source.exists()) {
      throw QuarantineException(
        QuarantineErrorKind.releaseFailed,
        tr('safetyErrorQuarantinedFileMissing'),
      );
    }
    await destination.create(recursive: true);
    final target = _uniqueFile(
      destination,
      file.fileName,
      overwrite: overwrite,
    );
    try {
      await source.rename(target.path);
    } catch (_) {
      try {
        await source.copy(target.path);
        await source.delete();
      } catch (e) {
        throw QuarantineException(
          QuarantineErrorKind.releaseFailed,
          tr('safetyErrorReleaseFailed', args: ['$e']),
        );
      }
    }
    return target;
  }

  Future<bool> delete(QuarantinedFile file) async {
    final source = File(_securePath(File(file.path)));
    if (await source.exists()) {
      await source.delete();
      return true;
    }
    return false;
  }

  Future<List<File>> listFiles() async {
    if (!await directory.exists()) return const [];
    final files = <File>[];
    await for (final entity in directory.list()) {
      if (entity is File && !_baseName(entity.path).startsWith('.part-')) {
        files.add(entity);
      }
    }
    return files;
  }

  String _securePath(File file) {
    final rootRaw = directory.absolute.path;
    String root;
    try {
      root = Directory(rootRaw).resolveSymbolicLinksSync();
    } catch (_) {
      root = Directory(rootRaw).absolute.path;
    }
    final absolute = file.absolute.path;
    String resolved;
    try {
      resolved = File(absolute).resolveSymbolicLinksSync();
    } catch (_) {
      resolved = File(absolute).absolute.path;
    }
    final separator = Platform.pathSeparator;
    final prefix = root.endsWith(separator) ? root : '$root$separator';
    if (!resolved.startsWith(prefix)) {
      throw QuarantineException(
        QuarantineErrorKind.notInQuarantine,
        tr('safetyErrorNotInQuarantine'),
      );
    }
    return resolved;
  }

  File _uniqueFile(Directory dir, String fileName, {bool overwrite = false}) {
    final separator = Platform.pathSeparator;
    final baseName = sanitizeDisplayFileName(fileName);
    final direct = File('${dir.path}$separator$baseName');
    if (overwrite || !direct.existsSync()) return direct;
    final dot = baseName.lastIndexOf('.');
    final stem = dot > 0 ? baseName.substring(0, dot) : baseName;
    final extension = dot > 0 ? baseName.substring(dot) : '';
    for (var index = 1; index < 10000; index++) {
      final candidate = File('${dir.path}$separator$stem ($index)$extension');
      if (!candidate.existsSync()) return candidate;
    }
    throw QuarantineException(
      QuarantineErrorKind.releaseFailed,
      tr('safetyErrorNoFreeFileName'),
    );
  }

  String _baseName(String path) {
    final separator = Platform.pathSeparator;
    final index = path.lastIndexOf(separator);
    return index >= 0 ? path.substring(index + 1) : path;
  }

  Future<void> _deleteIfExists(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> _discard(http.StreamedResponse response) async {
    try {
      await response.stream.listen(null).cancel();
    } catch (_) {}
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}
