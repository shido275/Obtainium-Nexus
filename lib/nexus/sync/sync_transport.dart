import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

enum SyncTransportErrorKind { notFound, auth, network, http, io }

class RemoteSyncFile {
  const RemoteSyncFile({
    required this.bytes,
    required this.revision,
    this.modifiedAt,
  });

  final Uint8List bytes;
  final String revision;
  final DateTime? modifiedAt;
}

class SyncRevisionConflictException implements Exception {
  const SyncRevisionConflictException();
}

class SyncTransportException implements Exception {
  const SyncTransportException(
    this.message, {
    this.kind = SyncTransportErrorKind.http,
    this.statusCode,
  });

  final String message;
  final SyncTransportErrorKind kind;
  final int? statusCode;

  @override
  String toString() => 'SyncTransportException(${kind.name}): $message';
}

abstract class SyncTransport {
  String get description;
  Future<RemoteSyncFile?> read();
  Future<RemoteSyncFile> write(
    Uint8List bytes, {
    required String? expectedRevision,
  });
  Future<void> close() async {}
}

String _sha256Revision(List<int> bytes) => 'sha256:${sha256.convert(bytes)}';

class FolderSyncTransport implements SyncTransport {
  FolderSyncTransport(
    String directoryPath, {
    this.fileName = 'obtainium-nexus-sync.obtainium',
  }) : directory = Directory(
         directoryPath.endsWith(Platform.pathSeparator)
             ? directoryPath.substring(0, directoryPath.length - 1)
             : directoryPath,
       );

  final Directory directory;
  final String fileName;

  File get file => File('${directory.path}${Platform.pathSeparator}$fileName');

  @override
  String get description => file.path;

  @override
  Future<void> close() async {}

  @override
  Future<RemoteSyncFile?> read() async {
    if (!await directory.exists()) {
      throw SyncTransportException(
        'Sync folder does not exist: ${directory.path}',
        kind: SyncTransportErrorKind.notFound,
      );
    }
    if (!await file.exists()) return null;
    try {
      final bytes = await file.readAsBytes();
      final stat = await file.stat();
      return RemoteSyncFile(
        bytes: bytes,
        revision: _sha256Revision(bytes),
        modifiedAt: stat.modified.toUtc(),
      );
    } on FileSystemException catch (e) {
      throw SyncTransportException(
        'Could not read sync file: ${e.message}',
        kind: SyncTransportErrorKind.io,
      );
    }
  }

  @override
  Future<RemoteSyncFile> write(
    Uint8List bytes, {
    required String? expectedRevision,
  }) async {
    if (!await directory.exists()) {
      throw SyncTransportException(
        'Sync folder does not exist: ${directory.path}',
        kind: SyncTransportErrorKind.notFound,
      );
    }
    try {
      final current = await read();
      if (expectedRevision == null) {
        if (current != null) throw const SyncRevisionConflictException();
      } else if (current == null || current.revision != expectedRevision) {
        throw const SyncRevisionConflictException();
      }
      final temp = File(
        '${file.path}.tmp-${DateTime.now().microsecondsSinceEpoch}',
      );
      await temp.writeAsBytes(bytes, flush: true);
      try {
        if (await file.exists()) await file.delete();
        await temp.rename(file.path);
      } catch (_) {
        if (await temp.exists()) await temp.delete();
        rethrow;
      }
      final stat = await file.stat();
      return RemoteSyncFile(
        bytes: bytes,
        revision: _sha256Revision(bytes),
        modifiedAt: stat.modified.toUtc(),
      );
    } on SyncRevisionConflictException {
      rethrow;
    } on SyncTransportException {
      rethrow;
    } on FileSystemException catch (e) {
      throw SyncTransportException(
        'Could not write sync file: ${e.message}',
        kind: SyncTransportErrorKind.io,
      );
    }
  }
}

class WebDavSyncTransport implements SyncTransport {
  WebDavSyncTransport(
    this.url, {
    this.username = '',
    this.password = '',
    http.Client? client,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final Uri url;
  final http.Client _client;
  final bool _ownsClient;
  final String username;
  final String password;

  @override
  String get description => url.toString();

  Map<String, String> get _authHeaders {
    if (username.isEmpty && password.isEmpty) return {};
    final token = base64Encode(utf8.encode('$username:$password'));
    return {HttpHeaders.authorizationHeader: 'Basic $token'};
  }

  bool _hasServerEtag(String revision) => !revision.startsWith('sha256:');

  @override
  Future<RemoteSyncFile?> read() async {
    final http.Response response;
    try {
      response = await _client.get(url, headers: {..._authHeaders});
    } on Exception catch (e) {
      throw SyncTransportException(
        'Network error: $e',
        kind: SyncTransportErrorKind.network,
      );
    }
    if (response.statusCode == 404) return null;
    _throwForStatusCode(response.statusCode);
    final bytes = response.bodyBytes;
    final etag = response.headers['etag']?.trim();
    final revision = etag != null && etag.isNotEmpty && !etag.startsWith('W/')
        ? etag
        : _sha256Revision(bytes);
    DateTime? modifiedAt;
    final lastModified = response.headers['last-modified'];
    if (lastModified != null) {
      try {
        modifiedAt = HttpDate.parse(lastModified).toUtc();
      } catch (_) {
        modifiedAt = null;
      }
    }
    return RemoteSyncFile(
      bytes: bytes,
      revision: revision,
      modifiedAt: modifiedAt,
    );
  }

  @override
  Future<RemoteSyncFile> write(
    Uint8List bytes, {
    required String? expectedRevision,
  }) async {
    final headers = <String, String>{
      ..._authHeaders,
      HttpHeaders.contentTypeHeader: 'application/octet-stream',
    };
    if (expectedRevision == null) {
      headers['If-None-Match'] = '*';
    } else if (_hasServerEtag(expectedRevision)) {
      headers['If-Match'] = expectedRevision;
    } else {
      final current = await read();
      if (current == null || current.revision != expectedRevision) {
        throw const SyncRevisionConflictException();
      }
    }
    final http.Response response;
    try {
      response = await _client.put(url, headers: headers, body: bytes);
    } on Exception catch (e) {
      throw SyncTransportException(
        'Network error: $e',
        kind: SyncTransportErrorKind.network,
      );
    }
    if (response.statusCode == 412) {
      throw const SyncRevisionConflictException();
    }
    _throwForStatusCode(response.statusCode);
    final etag = response.headers['etag']?.trim();
    final revision = etag != null && etag.isNotEmpty && !etag.startsWith('W/')
        ? etag
        : _sha256Revision(bytes);
    DateTime? modifiedAt;
    final lastModified = response.headers['last-modified'];
    if (lastModified != null) {
      try {
        modifiedAt = HttpDate.parse(lastModified).toUtc();
      } catch (_) {
        modifiedAt = null;
      }
    }
    return RemoteSyncFile(
      bytes: bytes,
      revision: revision,
      modifiedAt: modifiedAt,
    );
  }

  void _throwForStatusCode(int statusCode) {
    if (statusCode >= 200 && statusCode < 300) return;
    if (statusCode == 401 || statusCode == 403) {
      throw SyncTransportException(
        'WebDAV authentication failed',
        kind: SyncTransportErrorKind.auth,
        statusCode: statusCode,
      );
    }
    if (statusCode == 404) {
      throw SyncTransportException(
        'WebDAV resource was not found',
        kind: SyncTransportErrorKind.notFound,
        statusCode: statusCode,
      );
    }
    throw SyncTransportException(
      'WebDAV request failed with status $statusCode',
      statusCode: statusCode,
    );
  }

  @override
  Future<void> close() async {
    if (_ownsClient) _client.close();
  }
}
