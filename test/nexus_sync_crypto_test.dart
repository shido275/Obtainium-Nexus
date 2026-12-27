import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/sync/sync_crypto.dart';

void main() {
  const crypto = SyncCrypto(iterations: 1000);
  const passphrase = 'correct horse battery staple';
  final salt = Uint8List.fromList(List<int>.filled(16, 7));
  final nonce = Uint8List.fromList(List<int>.filled(12, 3));
  final payload = <String, dynamic>{
    'format': 'obtainium-nexus-sync-data',
    'schemaVersion': 1,
    'apps': {
      'com.example.app': {
        'url': 'https://example.com/private-app',
        'pinned': true,
      },
    },
    'settings': {'themeColor': 42},
  };

  test('encrypts and decrypts JSON with PBKDF2 and AES-256-GCM', () async {
    final envelopeText = await crypto.encryptJson(
      payload,
      passphrase,
      salt: salt,
      nonce: nonce,
    );
    final envelope = jsonDecode(envelopeText) as Map<String, dynamic>;
    expect(envelope['format'], SyncCrypto.format);
    expect(envelope['schemaVersion'], SyncCrypto.formatVersion);
    expect(envelope['kdf'], {
      'algorithm': SyncCrypto.kdfAlgorithm,
      'iterations': 1000,
      'salt': base64Encode(salt),
    });
    final cipher = envelope['cipher'] as Map<String, dynamic>;
    expect(cipher['algorithm'], SyncCrypto.cipherAlgorithm);
    expect(cipher['nonce'], base64Encode(nonce));
    expect(cipher['ciphertext'], isA<String>());
    expect(cipher['mac'], isA<String>());
    expect(envelopeText, isNot(contains('com.example.app')));
    expect(envelopeText, isNot(contains('private-app')));
    expect(envelopeText, isNot(contains(passphrase)));
    final clear = await crypto.decryptJson(envelopeText, passphrase);
    expect(clear, payload);
  });

  test('uses a fresh salt and nonce by default', () async {
    final first =
        jsonDecode(await crypto.encryptJson(payload, passphrase))
            as Map<String, dynamic>;
    final second =
        jsonDecode(await crypto.encryptJson(payload, passphrase))
            as Map<String, dynamic>;
    final firstKdf = first['kdf'] as Map<String, dynamic>;
    final secondKdf = second['kdf'] as Map<String, dynamic>;
    final firstCipher = first['cipher'] as Map<String, dynamic>;
    final secondCipher = second['cipher'] as Map<String, dynamic>;
    expect(firstKdf['salt'], isNot(secondKdf['salt']));
    expect(firstCipher['nonce'], isNot(secondCipher['nonce']));
    expect(firstCipher['ciphertext'], isNot(secondCipher['ciphertext']));
    expect(await crypto.decryptJson(jsonEncode(second), passphrase), payload);
  });

  test('rejects a wrong passphrase without returning plaintext', () async {
    final envelopeText = await crypto.encryptJson(
      payload,
      passphrase,
      salt: salt,
      nonce: nonce,
    );
    await expectLater(
      crypto.decryptJson(envelopeText, 'wrong horse battery staple'),
      throwsA(
        isA<SyncCryptoException>().having(
          (e) => e.code,
          'code',
          SyncCryptoError.wrongPassphraseOrDamaged,
        ),
      ),
    );
  });

  test('rejects tampered ciphertext, MAC, salt and nonce', () async {
    final original =
        jsonDecode(
              await crypto.encryptJson(
                payload,
                passphrase,
                salt: salt,
                nonce: nonce,
              ),
            )
            as Map<String, dynamic>;
    List<int> flip(String encoded) {
      final bytes = base64Decode(encoded);
      bytes[0] = bytes[0] ^ 0xFF;
      return bytes;
    }

    for (final mutate in <void Function(Map<String, dynamic>)>[
      (envelope) {
        final cipher = envelope['cipher'] as Map<String, dynamic>;
        cipher['ciphertext'] = base64Encode(
          flip(cipher['ciphertext'] as String),
        );
      },
      (envelope) {
        final cipher = envelope['cipher'] as Map<String, dynamic>;
        cipher['mac'] = base64Encode(flip(cipher['mac'] as String));
      },
      (envelope) {
        final cipher = envelope['cipher'] as Map<String, dynamic>;
        cipher['nonce'] = base64Encode(flip(cipher['nonce'] as String));
      },
      (envelope) {
        final kdf = envelope['kdf'] as Map<String, dynamic>;
        kdf['salt'] = base64Encode(flip(kdf['salt'] as String));
      },
    ]) {
      final tampered = jsonDecode(jsonEncode(original)) as Map<String, dynamic>;
      mutate(tampered);
      await expectLater(
        crypto.decryptJson(jsonEncode(tampered), passphrase),
        throwsA(isA<SyncCryptoException>()),
      );
    }
  });

  test(
    'distinguishes non-sync files, unsupported versions and damage',
    () async {
      await expectLater(
        crypto.decryptJson('{"schemaVersion":2,"apps":[]}', passphrase),
        throwsA(
          isA<SyncCryptoException>().having(
            (e) => e.code,
            'code',
            SyncCryptoError.notSyncFile,
          ),
        ),
      );
      await expectLater(
        crypto.decryptJson('not json', passphrase),
        throwsA(
          isA<SyncCryptoException>().having(
            (e) => e.code,
            'code',
            SyncCryptoError.notSyncFile,
          ),
        ),
      );
      final unsupported =
          jsonDecode(await crypto.encryptJson(payload, passphrase))
              as Map<String, dynamic>;
      unsupported['schemaVersion'] = 2;
      await expectLater(
        crypto.decryptJson(jsonEncode(unsupported), passphrase),
        throwsA(
          isA<SyncCryptoException>().having(
            (e) => e.code,
            'code',
            SyncCryptoError.unsupportedVersion,
          ),
        ),
      );
      final badIterations =
          jsonDecode(await crypto.encryptJson(payload, passphrase))
              as Map<String, dynamic>;
      (badIterations['kdf'] as Map<String, dynamic>)['iterations'] = 10;
      await expectLater(
        crypto.decryptJson(jsonEncode(badIterations), passphrase),
        throwsA(
          isA<SyncCryptoException>().having(
            (e) => e.code,
            'code',
            SyncCryptoError.damaged,
          ),
        ),
      );
    },
  );
}
