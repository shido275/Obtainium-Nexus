import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

enum SyncCryptoError {
  notSyncFile,
  unsupportedVersion,
  wrongPassphraseOrDamaged,
  damaged,
}

class SyncCryptoException implements Exception {
  const SyncCryptoException(this.code, [this.detail]);

  final SyncCryptoError code;
  final String? detail;

  @override
  String toString() => 'SyncCryptoException(${code.name}): $detail';
}

class SyncCrypto {
  const SyncCrypto({
    this.iterations = defaultIterations,
    this.saltLength = defaultSaltLength,
    this.nonceLength = defaultNonceLength,
  });

  static const int defaultIterations = 210000;
  static const int minIterations = 1000;
  static const int maxIterations = 2000000;
  static const int defaultSaltLength = 16;
  static const int defaultNonceLength = 12;
  static const String format = 'obtainium-nexus-sync';
  static const int formatVersion = 1;
  static const String kdfAlgorithm = 'PBKDF2-HMAC-SHA256';
  static const String cipherAlgorithm = 'AES-256-GCM';
  static final List<int> _aad = utf8.encode('obtainium-nexus-sync:v1');

  final int iterations;
  final int saltLength;
  final int nonceLength;

  Future<String> encryptJson(
    Map<String, dynamic> payload,
    String passphrase, {
    Uint8List? salt,
    Uint8List? nonce,
  }) async {
    if (passphrase.isEmpty) {
      throw const SyncCryptoException(
        SyncCryptoError.wrongPassphraseOrDamaged,
        'Passphrase is empty',
      );
    }
    final effectiveSalt = salt ?? _randomBytes(saltLength);
    final effectiveNonce = nonce ?? _randomBytes(nonceLength);
    if (effectiveSalt.length != saltLength ||
        effectiveNonce.length != nonceLength) {
      throw ArgumentError('Invalid salt or nonce length');
    }
    final key = await _deriveKey(passphrase, effectiveSalt, iterations);
    final cipher = AesGcm.with256bits();
    final box = await cipher.encrypt(
      utf8.encode(jsonEncode(payload)),
      secretKey: key,
      nonce: effectiveNonce,
      aad: _aad,
    );
    return jsonEncode({
      'format': format,
      'schemaVersion': formatVersion,
      'kdf': {
        'algorithm': kdfAlgorithm,
        'iterations': iterations,
        'salt': base64Encode(effectiveSalt),
      },
      'cipher': {
        'algorithm': cipherAlgorithm,
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'mac': base64Encode(box.mac.bytes),
      },
    });
  }

  Future<Map<String, dynamic>> decryptJson(
    String envelopeText,
    String passphrase,
  ) async {
    if (passphrase.isEmpty) {
      throw const SyncCryptoException(SyncCryptoError.wrongPassphraseOrDamaged);
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(envelopeText);
    } on FormatException {
      throw const SyncCryptoException(SyncCryptoError.notSyncFile);
    }
    if (decoded is! Map<String, dynamic>) {
      throw const SyncCryptoException(SyncCryptoError.notSyncFile);
    }
    if (decoded['format'] != format) {
      throw const SyncCryptoException(SyncCryptoError.notSyncFile);
    }
    final version = decoded['schemaVersion'];
    if (version is! int) {
      throw const SyncCryptoException(SyncCryptoError.notSyncFile);
    }
    if (version != formatVersion) {
      throw SyncCryptoException(
        SyncCryptoError.unsupportedVersion,
        'Version $version',
      );
    }
    final kdf = decoded['kdf'];
    final cipherData = decoded['cipher'];
    if (kdf is! Map<String, dynamic> || cipherData is! Map<String, dynamic>) {
      throw const SyncCryptoException(SyncCryptoError.damaged);
    }
    if (kdf['algorithm'] != kdfAlgorithm ||
        cipherData['algorithm'] != cipherAlgorithm) {
      throw const SyncCryptoException(SyncCryptoError.damaged);
    }
    final envelopeIterations = kdf['iterations'];
    if (envelopeIterations is! int ||
        envelopeIterations < minIterations ||
        envelopeIterations > maxIterations) {
      throw const SyncCryptoException(SyncCryptoError.damaged);
    }
    final salt = _decodeBase64(kdf['salt']);
    final nonce = _decodeBase64(cipherData['nonce']);
    final cipherText = _decodeBase64(cipherData['ciphertext']);
    final macBytes = _decodeBase64(cipherData['mac']);
    if (salt == null ||
        nonce == null ||
        cipherText == null ||
        macBytes == null) {
      throw const SyncCryptoException(SyncCryptoError.damaged);
    }
    if (salt.length < 16 || nonce.length != defaultNonceLength) {
      throw const SyncCryptoException(SyncCryptoError.damaged);
    }
    try {
      final key = await _deriveKey(passphrase, salt, envelopeIterations);
      final cipher = AesGcm.with256bits();
      final clearBytes = await cipher.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: key,
        aad: _aad,
      );
      final dynamic clearJson = jsonDecode(utf8.decode(clearBytes));
      if (clearJson is! Map<String, dynamic>) {
        throw const SyncCryptoException(SyncCryptoError.damaged);
      }
      return clearJson;
    } on SyncCryptoException {
      rethrow;
    } catch (_) {
      throw const SyncCryptoException(SyncCryptoError.wrongPassphraseOrDamaged);
    }
  }

  Future<SecretKey> _deriveKey(String passphrase, List<int> salt, int rounds) {
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: rounds,
      bits: 256,
    );
    return kdf.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
  }

  static Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  static Uint8List? _decodeBase64(Object? value) {
    if (value is! String || value.isEmpty) return null;
    try {
      return base64Decode(value);
    } on FormatException {
      return null;
    }
  }
}
