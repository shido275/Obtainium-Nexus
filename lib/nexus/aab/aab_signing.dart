import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/aab/aab_proto.dart';

// APK v2 signing, RSA key generation, the self-signed certificate and the
// APK writer follow the GPL-3.0 XFiles AAB installer implementation by the
// Local1st XFiles contributors, ported to Dart.

const int _sha256WithRsaAlgorithm = 0x0103;

class AabSigningKey {
  final BigInt modulus;
  final BigInt exponent;
  final BigInt privateExponent;

  const AabSigningKey({
    required this.modulus,
    required this.exponent,
    required this.privateExponent,
  });

  int get bits => modulus.bitLength;
}

class AabSigningIdentity {
  final AabSigningKey key;
  final Uint8List certificateDer;

  AabSigningIdentity(this.key, Uint8List certificateDer)
    : certificateDer = Uint8List.fromList(certificateDer);

  AabSigner get signer => AabSigner(key, certificateDer);
}

class AabIdentityLoadResult {
  final AabSigningIdentity identity;
  final bool regenerated;

  const AabIdentityLoadResult(this.identity, this.regenerated);
}

AabSigningIdentity? tryLoadAabIdentity(File file) {
  if (!file.existsSync()) return null;
  try {
    final decoded = jsonDecode(file.readAsStringSync());
    if (decoded is! Map) return null;
    if (decoded['version'] != 1) return null;
    final modulus = _parseHexBigInt(decoded['modulus']);
    final exponent = _parseHexBigInt(decoded['exponent']);
    final privateExponent = _parseHexBigInt(decoded['privateExponent']);
    final certificate = decoded['certificate'];
    if (modulus == null ||
        exponent == null ||
        privateExponent == null ||
        certificate is! String) {
      return null;
    }
    final modulusBits = modulus.bitLength;
    if (modulusBits < 1024 ||
        exponent <= BigInt.one ||
        exponent >= modulus ||
        privateExponent <= BigInt.zero ||
        privateExponent >= modulus) {
      return null;
    }
    final certBytes = base64Decode(certificate);
    if (certBytes.length < 64) return null;
    return AabSigningIdentity(
      AabSigningKey(
        modulus: modulus,
        exponent: exponent,
        privateExponent: privateExponent,
      ),
      Uint8List.fromList(certBytes),
    );
  } catch (_) {
    return null;
  }
}

AabIdentityLoadResult loadOrCreateAabIdentity(
  File file, {
  int bits = 2048,
  DateTime? now,
  String commonName = 'Obtainium Nexus AAB Installer',
}) {
  final existing = tryLoadAabIdentity(file);
  if (existing != null) return AabIdentityLoadResult(existing, false);
  if (file.existsSync()) {
    try {
      file.deleteSync();
    } catch (error) {
      throw AabException(
        AabErrorCode.signingFailed,
        'Cannot replace the invalid signing key: $error',
      );
    }
  }
  final key = generateRsaSigningKey(bits, Random.secure());
  final created = (now ?? DateTime.now().toUtc()).toUtc();
  final certificate = createSelfSignedCertificate(
    key,
    commonName: commonName,
    notBefore: created.subtract(const Duration(days: 1)),
    notAfter: created.add(const Duration(days: 36500)),
  );
  final identity = AabSigningIdentity(key, certificate);
  try {
    file.parent.createSync(recursive: true);
    final temp = File('${file.path}.tmp');
    temp.writeAsStringSync(
      jsonEncode({
        'version': 1,
        'modulus': key.modulus.toRadixString(16),
        'exponent': key.exponent.toRadixString(16),
        'privateExponent': key.privateExponent.toRadixString(16),
        'certificate': base64Encode(certificate),
      }),
      flush: true,
    );
    if (file.existsSync()) file.deleteSync();
    temp.renameSync(file.path);
  } catch (error) {
    throw AabException(
      AabErrorCode.signingFailed,
      'Cannot save the signing key: $error',
    );
  }
  return AabIdentityLoadResult(identity, true);
}

BigInt? _parseHexBigInt(Object? value) {
  if (value is! String || value.isEmpty) return null;
  if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(value)) return null;
  return BigInt.tryParse(value, radix: 16);
}

AabSigningKey generateRsaSigningKey(int bits, Random random) {
  if (bits < 1024 || bits % 8 != 0) {
    throw ArgumentError.value(bits, 'bits', 'Must be a multiple of 8');
  }
  final exponent = BigInt.from(65537);
  final half = bits ~/ 2;
  while (true) {
    final p = _randomPrime(half, random);
    final q = _randomPrime(half, random);
    if (p == q) continue;
    final modulus = p * q;
    if (modulus.bitLength != bits) continue;
    final phi = (p - BigInt.one) * (q - BigInt.one);
    if (phi % exponent == BigInt.zero) continue;
    try {
      final privateExponent = exponent.modInverse(phi);
      return AabSigningKey(
        modulus: modulus,
        exponent: exponent,
        privateExponent: privateExponent,
      );
    } on UnsupportedError {
      continue;
    }
  }
}

BigInt _randomPrime(int bits, Random random) {
  const smallPrimes = [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37, 41, 43, 47];
  final byteCount = (bits + 7) ~/ 8;
  while (true) {
    final bytes = Uint8List(byteCount);
    for (var i = 0; i < byteCount; i++) {
      bytes[i] = random.nextInt(256);
    }
    final excess = byteCount * 8 - bits;
    if (excess > 0) bytes[0] &= 0xff >> excess;
    bytes[0] |= 0xc0 >> excess;
    bytes[byteCount - 1] |= 1;
    final candidate = bytesToBigInt(bytes);
    var divisible = false;
    for (final prime in smallPrimes) {
      if (candidate == BigInt.from(prime)) return candidate;
      if (candidate % BigInt.from(prime) == BigInt.zero) {
        divisible = true;
        break;
      }
    }
    if (divisible) continue;
    if (_isProbablePrime(candidate, random)) return candidate;
  }
}

bool _isProbablePrime(BigInt n, Random random) {
  if (n < BigInt.from(2)) return false;
  var d = n - BigInt.one;
  var r = 0;
  while (d.isEven) {
    d >>= 1;
    r++;
  }
  bool isWitness(BigInt base) {
    var x = base.modPow(d, n);
    if (x == BigInt.one || x == n - BigInt.one) return false;
    for (var i = 1; i < r; i++) {
      x = (x * x) % n;
      if (x == n - BigInt.one) return false;
    }
    return true;
  }

  for (final base in const [2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37]) {
    final value = BigInt.from(base);
    if (value >= n - BigInt.one) continue;
    if (isWitness(value)) return false;
  }
  final range = n - BigInt.from(3);
  if (range <= BigInt.zero) return true;
  for (var i = 0; i < 4; i++) {
    final base =
        (_randomBigInt(range.bitLength, random) % range) + BigInt.from(2);
    if (isWitness(base)) return false;
  }
  return true;
}

BigInt _randomBigInt(int bits, Random random) {
  if (bits <= 0) return BigInt.zero;
  final bytes = Uint8List((bits + 7) ~/ 8);
  for (var i = 0; i < bytes.length; i++) {
    bytes[i] = random.nextInt(256);
  }
  final excess = bytes.length * 8 - bits;
  if (excess > 0) bytes[0] &= 0xff >> excess;
  return bytesToBigInt(bytes);
}

BigInt bytesToBigInt(List<int> bytes) {
  var result = BigInt.zero;
  for (final byte in bytes) {
    result = (result << 8) | BigInt.from(byte & 0xff);
  }
  return result;
}

Uint8List bigIntToFixedBytes(BigInt value, int length) {
  final raw = _bigIntUnsigned(value);
  if (raw.length > length) {
    throw const AabException(
      AabErrorCode.signingFailed,
      'The signature does not fit the key size',
    );
  }
  final out = Uint8List(length);
  out.setRange(length - raw.length, length, raw);
  return out;
}

Uint8List _bigIntUnsigned(BigInt value) {
  if (value == BigInt.zero) return Uint8List(0);
  if (value < BigInt.zero) {
    throw ArgumentError.value(value, 'value', 'Must not be negative');
  }
  var hex = value.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

Uint8List rsaSignPkcs1Sha256(AabSigningKey key, List<int> data) {
  const digestInfoPrefix = [
    0x30,
    0x31,
    0x30,
    0x0d,
    0x06,
    0x09,
    0x60,
    0x86,
    0x48,
    0x01,
    0x65,
    0x03,
    0x04,
    0x02,
    0x01,
    0x05,
    0x00,
    0x04,
    0x20,
  ];
  final digest = sha256.convert(data).bytes;
  final keyBytes = (key.modulus.bitLength + 7) ~/ 8;
  final infoLength = digestInfoPrefix.length + digest.length;
  if (keyBytes < infoLength + 11) {
    throw const AabException(
      AabErrorCode.signingFailed,
      'The signing key is too small',
    );
  }
  final encoded = Uint8List(keyBytes);
  encoded[0] = 0x00;
  encoded[1] = 0x01;
  final padding = keyBytes - infoLength - 3;
  encoded.fillRange(2, 2 + padding, 0xff);
  encoded[2 + padding] = 0x00;
  encoded.setRange(
    3 + padding,
    3 + padding + digestInfoPrefix.length,
    digestInfoPrefix,
  );
  encoded.setRange(3 + padding + digestInfoPrefix.length, keyBytes, digest);
  final signature = bytesToBigInt(
    encoded,
  ).modPow(key.privateExponent, key.modulus);
  return bigIntToFixedBytes(signature, keyBytes);
}

Uint8List _der(int tag, List<List<int>> parts) {
  var length = 0;
  for (final part in parts) {
    length += part.length;
  }
  final builder = BytesBuilder(copy: false);
  builder.addByte(tag);
  if (length < 0x80) {
    builder.addByte(length);
  } else {
    final octets = <int>[];
    var remaining = length;
    while (remaining > 0) {
      octets.add(remaining & 0xff);
      remaining >>= 8;
    }
    builder.addByte(0x80 | octets.length);
    for (final octet in octets.reversed) {
      builder.addByte(octet);
    }
  }
  for (final part in parts) {
    builder.add(part);
  }
  return builder.takeBytes();
}

Uint8List _derInteger(BigInt value) {
  var bytes = _bigIntUnsigned(value);
  if (bytes.isEmpty) {
    return _der(0x02, [
      Uint8List.fromList([0]),
    ]);
  }
  if ((bytes[0] & 0x80) != 0) {
    final padded = Uint8List(bytes.length + 1);
    padded[0] = 0;
    padded.setRange(1, padded.length, bytes);
    bytes = padded;
  }
  return _der(0x02, [bytes]);
}

Uint8List _derBitString(Uint8List bytes) {
  final content = Uint8List(bytes.length + 1);
  content[0] = 0;
  content.setRange(1, content.length, bytes);
  return _der(0x03, [content]);
}

final Uint8List _oidSha256WithRsa = Uint8List.fromList([
  0x06,
  0x09,
  0x2a,
  0x86,
  0x48,
  0x86,
  0xf7,
  0x0d,
  0x01,
  0x01,
  0x0b,
]);
final Uint8List _oidCommonName = Uint8List.fromList([
  0x06,
  0x03,
  0x55,
  0x04,
  0x03,
]);
final Uint8List _derNull = Uint8List.fromList([0x05, 0x00]);

Uint8List _rsaPublicKeyDer(AabSigningKey key) =>
    _der(0x30, [_derInteger(key.modulus), _derInteger(key.exponent)]);

Uint8List _subjectPublicKeyInfo(AabSigningKey key) {
  final algorithm = _der(0x30, [
    Uint8List.fromList([
      0x06,
      0x09,
      0x2a,
      0x86,
      0x48,
      0x86,
      0xf7,
      0x0d,
      0x01,
      0x01,
      0x01,
    ]),
    _derNull,
  ]);
  return _der(0x30, [algorithm, _derBitString(_rsaPublicKeyDer(key))]);
}

String _twoDigits(int value) => value.toString().padLeft(2, '0');

Uint8List _derTime(DateTime date) {
  final utc = date.toUtc();
  if (utc.year < 2050) {
    final text =
        '${_twoDigits(utc.year % 100)}${_twoDigits(utc.month)}'
        '${_twoDigits(utc.day)}${_twoDigits(utc.hour)}'
        '${_twoDigits(utc.minute)}${_twoDigits(utc.second)}Z';
    return _der(0x17, [ascii.encode(text)]);
  }
  final text =
      '${utc.year.toString().padLeft(4, '0')}${_twoDigits(utc.month)}'
      '${_twoDigits(utc.day)}${_twoDigits(utc.hour)}'
      '${_twoDigits(utc.minute)}${_twoDigits(utc.second)}Z';
  return _der(0x18, [ascii.encode(text)]);
}

Uint8List createSelfSignedCertificate(
  AabSigningKey key, {
  required String commonName,
  required DateTime notBefore,
  required DateTime notAfter,
  BigInt? serial,
}) {
  final serialNumber =
      serial ?? ((_randomBigInt(158, Random.secure())) | (BigInt.one << 158));
  final algorithm = _der(0x30, [_oidSha256WithRsa, _derNull]);
  final name = _der(0x30, [
    _der(0x31, [
      _der(0x30, [
        _oidCommonName,
        _der(0x0c, [utf8.encode(commonName)]),
      ]),
    ]),
  ]);
  final tbs = _der(0x30, [
    _der(0xa0, [_derInteger(BigInt.from(2))]),
    _derInteger(serialNumber),
    algorithm,
    name,
    _der(0x30, [_derTime(notBefore), _derTime(notAfter)]),
    name,
    _subjectPublicKeyInfo(key),
  ]);
  final signature = rsaSignPkcs1Sha256(key, tbs);
  return _der(0x30, [tbs, algorithm, _derBitString(signature)]);
}

class AabSigner {
  final AabSigningKey key;
  final Uint8List certificateDer;
  late final Uint8List publicKeyDer = _subjectPublicKeyInfo(key);

  AabSigner(this.key, Uint8List certificateDer)
    : certificateDer = Uint8List.fromList(certificateDer);

  Uint8List sign(List<int> data) => rsaSignPkcs1Sha256(key, data);
}

class ApkWriter {
  static const int _chunkSize = 1 << 20;
  static const int _sigLocal = 0x04034b50;
  static const int _sigCentral = 0x02014b50;
  static const int _sigEnd = 0x06054b50;
  static const int _localHeader = 30;
  static const int _flagUtf8 = 0x0800;
  static const int _dos1980 = 0x00210000;
  static const int _extraAlignment = 0xd935;
  static const int _alignmentField = 6;
  static const int _max32 = 0xfffffffe;
  static const int _maxEntries = 0xfffe;
  static const int _signatureV2 = 0x7109871a;

  final RandomAccessFile _out;
  final AabSigner _signer;
  final Uint8List _chunk = Uint8List(_chunkSize);
  final LittleEndian _directory = LittleEndian(1 << 14);
  final List<Uint8List> _digests = [];
  int _filled = 0;
  int _flushed = 0;
  int _count = 0;

  ApkWriter(this._out, this._signer);

  int get _position => _flushed + _filled;

  void add(
    String path,
    Uint8List bytes, {
    bool forceStored = false,
    int alignment = 4,
  }) {
    final start = _position;
    final nameBytes = Uint8List.fromList(utf8.encode(path));
    if (nameBytes.length > 0xffff) {
      throw const AabException(
        AabErrorCode.outputFailed,
        'An APK file name is too long',
      );
    }
    final crc = _crc32(bytes);
    final int method;
    final Uint8List data;
    if (forceStored || bytes.isEmpty) {
      method = 0;
      data = bytes;
    } else {
      final deflated = Uint8List.fromList(
        ZLibCodec(raw: true, level: 6).encode(bytes),
      );
      if (deflated.length < bytes.length) {
        method = 8;
        data = deflated;
      } else {
        method = 0;
        data = bytes;
      }
    }
    final packedSize = data.length;
    final size = bytes.length;
    if (start > _max32 ||
        packedSize > _max32 ||
        size > _max32 ||
        ++_count > _maxEntries) {
      throw const AabException(
        AabErrorCode.outputFailed,
        'The app is too large for an APK',
      );
    }
    final isStored = method == 0;
    final dataStart = start + _localHeader + nameBytes.length + _alignmentField;
    var extra = isStored
        ? _alignmentField + ((-dataStart) & (alignment - 1))
        : 0;
    if (extra > 0xffff) extra -= alignment;
    final common = LittleEndian(26)
      ..u16(isStored ? 10 : 20)
      ..u16(_flagUtf8)
      ..u16(method)
      ..u32(_dos1980)
      ..u32(crc)
      ..u32(packedSize)
      ..u32(size)
      ..u16(nameBytes.length);
    final local = LittleEndian(_localHeader + nameBytes.length + extra)
      ..u32(_sigLocal)
      ..appendBuffer(common)
      ..u16(extra)
      ..appendBytes(nameBytes);
    if (extra < _alignmentField) {
      local.zeros(extra);
    } else {
      local.u16(_extraAlignment);
      local.u16(extra - 4);
      local.u16(alignment);
      local.zeros(extra - _alignmentField);
    }
    _write(local.view());
    _write(data);
    _directory
      ..u32(_sigCentral)
      ..u16(20)
      ..appendBuffer(common)
      ..zeros(12)
      ..u32(start)
      ..appendBytes(nameBytes);
  }

  void finish() {
    final directoryStart = _position;
    _flushChunk();
    final directoryBytes = _directory.view();
    for (var at = 0; at < _directory.size; at += _chunkSize) {
      final length = min(_chunkSize, _directory.size - at);
      _digests.add(_digestBytes(directoryBytes, at, length));
    }
    final unsignedEnd = _end(directoryStart, _directory.size);
    _digests.add(_digestBytes(unsignedEnd.view(), 0, unsignedEnd.size));
    final top = LittleEndian(5)
      ..u8(0x5a)
      ..u32(_digests.length);
    final topBuilder = BytesBuilder(copy: false)..add(top.view());
    for (final digest in _digests) {
      topBuilder.add(digest);
    }
    final fileDigest = Uint8List.fromList(
      sha256.convert(topBuilder.takeBytes()).bytes,
    );
    final block = _signingBlock(fileDigest).view();
    if (directoryStart + block.length + _directory.size > _max32) {
      throw const AabException(
        AabErrorCode.outputFailed,
        'The app is too large for an APK',
      );
    }
    _out.writeFromSync(block);
    _out.writeFromSync(directoryBytes);
    final end = _end(directoryStart + block.length, _directory.size);
    _out.writeFromSync(end.view());
    _out.flushSync();
  }

  void _write(List<int> bytes) {
    var at = 0;
    while (at < bytes.length) {
      final count = min(bytes.length - at, _chunkSize - _filled);
      _chunk.setRange(_filled, _filled + count, bytes, at);
      _filled += count;
      at += count;
      if (_filled == _chunkSize) _flushChunk();
    }
  }

  void _flushChunk() {
    if (_filled == 0) return;
    _digests.add(_digestBytes(_chunk, 0, _filled));
    _out.writeFromSync(_chunk, 0, _filled);
    _flushed += _filled;
    _filled = 0;
  }

  static Uint8List _digestBytes(List<int> bytes, int offset, int length) {
    final prefix = LittleEndian(5)
      ..u8(0xa5)
      ..u32(length);
    final input = Uint8List(5 + length);
    input.setRange(0, 5, prefix.view());
    input.setRange(5, 5 + length, bytes, offset);
    return Uint8List.fromList(sha256.convert(input).bytes);
  }

  LittleEndian _end(int directoryOffset, int directorySize) => LittleEndian(22)
    ..u32(_sigEnd)
    ..u32(0)
    ..u16(_count)
    ..u16(_count)
    ..u32(directorySize)
    ..u32(directoryOffset)
    ..u16(0);

  LittleEndian _signingBlock(Uint8List digest) {
    final signedData = LittleEndian();
    _sized(signedData, () {
      _sized(signedData, () {
        signedData.u32(_sha256WithRsaAlgorithm);
        _sized(signedData, () => signedData.appendBytes(digest));
      });
    });
    _sized(signedData, () {
      _sized(signedData, () => signedData.appendBytes(_signer.certificateDer));
    });
    _sized(signedData, () {});
    final signature = _signer.sign(signedData.view());
    final value = LittleEndian();
    _sized(value, () {
      _sized(value, () {
        _sized(value, () => value.appendBytes(signedData.view()));
        _sized(value, () {
          _sized(value, () {
            value.u32(_sha256WithRsaAlgorithm);
            _sized(value, () => value.appendBytes(signature));
          });
        });
        _sized(value, () => value.appendBytes(_signer.publicKeyDer));
      });
    });
    final size = 8 + 4 + value.size + 8 + 16;
    return LittleEndian()
      ..u64(size)
      ..u64(value.size + 4)
      ..u32(_signatureV2)
      ..appendBuffer(value)
      ..u64(size)
      ..appendBytes(ascii.encode('APK Sig Block 42'));
  }

  static void _sized(LittleEndian out, void Function() content) {
    final at = out.size;
    out.u32(0);
    content();
    out.set32(at, out.size - at - 4);
  }

  static final List<int> _crcTable = List<int>.generate(256, (n) {
    var value = n;
    for (var i = 0; i < 8; i++) {
      value = (value & 1) != 0 ? 0xedb88320 ^ (value >> 1) : value >> 1;
    }
    return value;
  });

  static int _crc32(List<int> bytes) {
    var crc = 0xffffffff;
    for (final byte in bytes) {
      crc = _crcTable[(crc ^ byte) & 0xff] ^ (crc >> 8);
    }
    return (crc ^ 0xffffffff) & 0xffffffff;
  }
}
