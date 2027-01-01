import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/sync/sync_transport.dart';

String? _header(http.BaseRequest request, String name) {
  for (final entry in request.headers.entries) {
    if (entry.key.toLowerCase() == name.toLowerCase()) return entry.value;
  }
  return null;
}

void main() {
  group('FolderSyncTransport', () {
    late Directory tempDir;
    late FolderSyncTransport transport;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_sync_folder_');
      transport = FolderSyncTransport(tempDir.path);
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test(
      'reads null before the first write and returns content revisions',
      () async {
        expect(await transport.read(), isNull);
        final bytes = Uint8List.fromList(utf8.encode('first'));
        final written = await transport.write(bytes, expectedRevision: null);
        expect(written.revision, startsWith('sha256:'));
        expect(written.modifiedAt, isNotNull);
        final read = await transport.read();
        expect(read, isNotNull);
        expect(read!.bytes, bytes);
        expect(read.revision, written.revision);
      },
    );

    test(
      'rejects a stale expected revision without changing the file',
      () async {
        final first = await transport.write(
          Uint8List.fromList(utf8.encode('first')),
          expectedRevision: null,
        );
        await transport.write(
          Uint8List.fromList(utf8.encode('second')),
          expectedRevision: first.revision,
        );
        await expectLater(
          transport.write(
            Uint8List.fromList(utf8.encode('overwrite')),
            expectedRevision: first.revision,
          ),
          throwsA(isA<SyncRevisionConflictException>()),
        );
        final read = await transport.read();
        expect(utf8.decode(read!.bytes), 'second');
        final third = await transport.write(
          Uint8List.fromList(utf8.encode('third')),
          expectedRevision: read.revision,
        );
        expect(third.revision, isNot(read.revision));
        expect(utf8.decode((await transport.read())!.bytes), 'third');
      },
    );

    test(
      'rejects creating over an existing file with null expected revision',
      () async {
        await transport.write(
          Uint8List.fromList(utf8.encode('existing')),
          expectedRevision: null,
        );
        await expectLater(
          transport.write(
            Uint8List.fromList(utf8.encode('new')),
            expectedRevision: null,
          ),
          throwsA(isA<SyncRevisionConflictException>()),
        );
        expect(utf8.decode((await transport.read())!.bytes), 'existing');
      },
    );

    test('reports a missing sync folder', () async {
      final missing = FolderSyncTransport(
        '${tempDir.path}${Platform.pathSeparator}missing',
      );
      await expectLater(
        missing.read(),
        throwsA(
          isA<SyncTransportException>().having(
            (e) => e.kind,
            'kind',
            SyncTransportErrorKind.notFound,
          ),
        ),
      );
      await expectLater(
        missing.write(Uint8List(0), expectedRevision: null),
        throwsA(
          isA<SyncTransportException>().having(
            (e) => e.kind,
            'kind',
            SyncTransportErrorKind.notFound,
          ),
        ),
      );
    });
  });

  group('WebDavSyncTransport', () {
    final url = Uri.parse('https://dav.example.com/files/sync.obtainium');
    const username = 'alice';
    const password = 'app-password';

    test('reads, guards writes with ETags and sends basic auth', () async {
      final files = <String, Uint8List>{};
      final etags = <String, String>{};
      var version = 0;
      String? seenAuth;
      final methods = <String>[];
      final client = MockClient((request) async {
        methods.add(request.method);
        seenAuth = _header(request, 'authorization');
        final key = request.url.toString();
        if (request.method == 'GET') {
          if (!files.containsKey(key)) return http.Response('', 404);
          return http.Response.bytes(
            files[key]!,
            200,
            headers: {
              'etag': etags[key]!,
              'last-modified': HttpDate.format(DateTime.utc(2026, 1, 2)),
            },
          );
        }
        if (request.method == 'PUT') {
          final ifNoneMatch = _header(request, 'if-none-match');
          final ifMatch = _header(request, 'if-match');
          if (ifNoneMatch == '*' && files.containsKey(key)) {
            return http.Response('', 412);
          }
          if (ifMatch != null && etags[key] != ifMatch) {
            return http.Response('', 412);
          }
          files[key] = Uint8List.fromList(request.bodyBytes);
          final etag = '"v${++version}"';
          etags[key] = etag;
          return http.Response(
            '',
            201,
            headers: {
              'etag': etag,
              'last-modified': HttpDate.format(DateTime.utc(2026, 1, 3)),
            },
          );
        }
        return http.Response('', 405);
      });
      final transport = WebDavSyncTransport(
        url,
        username: username,
        password: password,
        client: client,
      );
      expect(await transport.read(), isNull);
      final first = await transport.write(
        Uint8List.fromList(utf8.encode('one')),
        expectedRevision: null,
      );
      expect(first.revision, '"v1"');
      expect(first.modifiedAt, DateTime.utc(2026, 1, 3));
      expect(
        seenAuth,
        'Basic ${base64Encode(utf8.encode('$username:$password'))}',
      );
      final read = await transport.read();
      expect(read, isNotNull);
      expect(utf8.decode(read!.bytes), 'one');
      expect(read.revision, '"v1"');
      expect(read.modifiedAt, DateTime.utc(2026, 1, 2));
      final second = await transport.write(
        Uint8List.fromList(utf8.encode('two')),
        expectedRevision: '"v1"',
      );
      expect(second.revision, '"v2"');
      await expectLater(
        transport.write(
          Uint8List.fromList(utf8.encode('stale')),
          expectedRevision: '"v1"',
        ),
        throwsA(isA<SyncRevisionConflictException>()),
      );
      await expectLater(
        transport.write(
          Uint8List.fromList(utf8.encode('create')),
          expectedRevision: null,
        ),
        throwsA(isA<SyncRevisionConflictException>()),
      );
      expect(utf8.decode((await transport.read())!.bytes), 'two');
      expect(methods, containsAll(['GET', 'PUT']));
    });

    test(
      'falls back to content hashes when the server sends no ETag',
      () async {
        final files = <String, Uint8List>{};
        var putCalls = 0;
        final client = MockClient((request) async {
          final key = request.url.toString();
          if (request.method == 'GET') {
            if (!files.containsKey(key)) return http.Response('', 404);
            return http.Response.bytes(files[key]!, 200);
          }
          if (request.method == 'PUT') {
            putCalls++;
            final ifMatch = _header(request, 'if-match');
            if (ifMatch != null) return http.Response('', 412);
            files[key] = Uint8List.fromList(request.bodyBytes);
            return http.Response('', 204);
          }
          return http.Response('', 405);
        });
        final transport = WebDavSyncTransport(url, client: client);
        final first = await transport.write(
          Uint8List.fromList(utf8.encode('one')),
          expectedRevision: null,
        );
        expect(first.revision, startsWith('sha256:'));
        expect(await transport.read(), isNotNull);
        final second = await transport.write(
          Uint8List.fromList(utf8.encode('two')),
          expectedRevision: first.revision,
        );
        expect(second.revision, startsWith('sha256:'));
        expect(second.revision, isNot(first.revision));
        expect(putCalls, 2);
        await expectLater(
          transport.write(
            Uint8List.fromList(utf8.encode('stale')),
            expectedRevision: first.revision,
          ),
          throwsA(isA<SyncRevisionConflictException>()),
        );
        expect(putCalls, 2, reason: 'stale hash must be rejected before PUT');
        expect(utf8.decode((await transport.read())!.bytes), 'two');
      },
    );

    test('maps authentication, HTTP and network failures', () async {
      final unauthorized = WebDavSyncTransport(
        url,
        client: MockClient((_) async => http.Response('', 401)),
      );
      await expectLater(
        unauthorized.read(),
        throwsA(
          isA<SyncTransportException>().having(
            (e) => e.kind,
            'kind',
            SyncTransportErrorKind.auth,
          ),
        ),
      );
      final serverError = WebDavSyncTransport(
        url,
        client: MockClient((_) async => http.Response('', 500)),
      );
      await expectLater(
        serverError.read(),
        throwsA(
          isA<SyncTransportException>().having(
            (e) => e.statusCode,
            'statusCode',
            500,
          ),
        ),
      );
      final offline = WebDavSyncTransport(
        url,
        client: MockClient((_) async {
          throw http.ClientException('offline');
        }),
      );
      await expectLater(
        offline.read(),
        throwsA(
          isA<SyncTransportException>().having(
            (e) => e.kind,
            'kind',
            SyncTransportErrorKind.network,
          ),
        ),
      );
      await expectLater(
        offline.write(Uint8List(0), expectedRevision: null),
        throwsA(
          isA<SyncTransportException>().having(
            (e) => e.kind,
            'kind',
            SyncTransportErrorKind.network,
          ),
        ),
      );
    });
  });
}
