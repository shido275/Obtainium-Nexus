import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';

CloudSession _session({
  String access = 'access-1',
  String refresh = 'refresh-1',
}) {
  return CloudSession(
    accessToken: access,
    refreshToken: refresh,
    expiresAt: DateTime.utc(2026, 12, 27, 12),
    userId: 'user-1',
    email: 'user@example.com',
  );
}

void main() {
  group('CloudSession serialization', () {
    test('round-trips through JSON', () {
      final original = _session();
      final restored = CloudSession.fromJson(original.toJson());
      expect(restored.accessToken, original.accessToken);
      expect(restored.refreshToken, original.refreshToken);
      expect(restored.expiresAt, original.expiresAt);
      expect(restored.userId, original.userId);
      expect(restored.email, original.email);
      expect(restored.tokenType, 'bearer');
    });

    test('rejects incomplete stored session', () {
      for (final raw in <Object?>[
        null,
        <String, dynamic>{},
        <String, dynamic>{'access_token': 'a'},
        <String, dynamic>{
          'access_token': 'a',
          'refresh_token': 'r',
          'expires_at': 'not-a-date',
          'user_id': 'u',
        },
      ]) {
        expect(
          () => CloudSession.fromJson(raw),
          throwsA(isA<CloudApiException>()),
        );
      }
    });

    test('expiry check honours skew', () {
      final now = DateTime.utc(2026, 12, 27, 11, 59, 30);
      final session = CloudSession(
        accessToken: 'a',
        refreshToken: 'r',
        expiresAt: DateTime.utc(2026, 12, 27, 12),
        userId: 'u',
      );
      expect(session.isExpired(now), isTrue);
      expect(session.isExpired(now, skew: Duration.zero), isFalse);
      expect(session.isExpired(DateTime.utc(2026, 12, 27, 12, 0, 1)), isTrue);
    });
  });

  group('FileCloudSessionStore', () {
    late Directory dir;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('nexus_cloud_session_');
    });

    tearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });

    test('saves, loads and clears a session in its own file', () async {
      final store = FileCloudSessionStore.inDirectory(dir);
      expect(store.file.path, endsWith('nexus_cloud_session.json'));
      expect(await store.load(), isNull);

      final session = _session();
      await store.save(session);
      expect(await store.file.exists(), isTrue);
      expect(store.file.path, isNot(endsWith('.tmp')));
      final decoded =
          jsonDecode(await store.file.readAsString()) as Map<String, dynamic>;
      expect(decoded['format'], FileCloudSessionStore.format);
      expect(decoded['schemaVersion'], FileCloudSessionStore.schemaVersion);

      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.accessToken, session.accessToken);
      expect(loaded.refreshToken, session.refreshToken);
      expect(loaded.userId, session.userId);
      expect(loaded.expiresAt, session.expiresAt);

      await store.save(_session(access: 'access-2', refresh: 'refresh-2'));
      final replaced = await store.load();
      expect(replaced!.accessToken, 'access-2');

      await store.clear();
      expect(await store.load(), isNull);
      expect(await store.file.exists(), isFalse);
    });

    test('ignores corrupt or wrong-format files', () async {
      final store = FileCloudSessionStore.inDirectory(dir);
      await store.file.writeAsString('not json');
      expect(await store.load(), isNull);

      await store.file.writeAsString(
        jsonEncode({
          'format': 'other',
          'schemaVersion': 1,
          'session': _session().toJson(),
        }),
      );
      expect(await store.load(), isNull);

      await store.file.writeAsString(
        jsonEncode({
          'format': FileCloudSessionStore.format,
          'schemaVersion': 99,
          'session': _session().toJson(),
        }),
      );
      expect(await store.load(), isNull);
    });
  });

  group('MemoryCloudSessionStore', () {
    test('round-trips and clears', () async {
      final store = MemoryCloudSessionStore();
      expect(await store.load(), isNull);
      await store.save(_session());
      expect((await store.load())!.userId, 'user-1');
      await store.clear();
      expect(await store.load(), isNull);
    });
  });
}
