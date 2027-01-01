import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/conversion_process.dart';

const String defaultDebugKeyAlias = 'androiddebugkey';
const String defaultDebugKeystorePassword = 'android';

class KeystoreCredentials {
  final String path;
  final String alias;
  final String storePassword;
  final String keyPassword;

  const KeystoreCredentials({
    required this.path,
    required this.alias,
    required this.storePassword,
    String? keyPassword,
  }) : keyPassword = keyPassword ?? storePassword;

  List<String> get secrets => [storePassword, keyPassword];

  @override
  String toString() =>
      'KeystoreCredentials(path: $path, alias: $alias, passwords: ***)';
}

enum KeystoreKind { generatedDebug, imported }

class KeystoreMetadata {
  final String id;
  final String fileName;
  final String alias;
  final KeystoreKind kind;
  final DateTime createdAt;
  final String? displayName;

  const KeystoreMetadata({
    required this.id,
    required this.fileName,
    required this.alias,
    required this.kind,
    required this.createdAt,
    this.displayName,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'fileName': fileName,
    'alias': alias,
    'kind': kind.name,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'displayName': displayName,
  };

  factory KeystoreMetadata.fromJson(Object? json) {
    if (json is! Map) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore metadata entry is invalid',
      );
    }
    final id = json['id'];
    final fileName = json['fileName'];
    final alias = json['alias'];
    final kindName = json['kind'];
    final createdAtRaw = json['createdAt'];
    final createdAt = createdAtRaw is String
        ? DateTime.tryParse(createdAtRaw)
        : null;
    final kind = kindName is String
        ? KeystoreKind.values.where((e) => e.name == kindName).firstOrNull
        : null;
    if (id is! String ||
        fileName is! String ||
        alias is! String ||
        kind == null ||
        createdAt == null) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore metadata entry is incomplete',
      );
    }
    final displayName = json['displayName'];
    return KeystoreMetadata(
      id: id,
      fileName: fileName,
      alias: alias,
      kind: kind,
      createdAt: createdAt,
      displayName: displayName is String ? displayName : null,
    );
  }
}

class KeystoreService {
  static const String metadataFileName = 'keystores.json';
  static const List<String> supportedExtensions = [
    '.jks',
    '.keystore',
    '.p12',
    '.pfx',
    '.bks',
  ];
  static final RegExp _aliasPattern = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

  final Directory directory;
  final ConversionProcessRunner _runner;
  final String? Function() _resolveKeytool;
  final DateTime Function() _now;
  final String Function() _newId;

  KeystoreService({
    required this.directory,
    ConversionProcessRunner? runner,
    ConversionToolLocator? toolLocator,
    String? keytoolPath,
    DateTime Function()? now,
    String Function()? idGenerator,
  }) : _runner = runner ?? defaultConversionProcessRunner,
       _resolveKeytool = keytoolPath != null
           ? (() => keytoolPath)
           : ((toolLocator ?? ConversionToolLocator()).findKeytool),
       _now = now ?? DateTime.now,
       _newId = idGenerator ?? _defaultIdGenerator;

  static String _defaultIdGenerator() {
    final time = DateTime.now().microsecondsSinceEpoch.toRadixString(16);
    final random = Random.secure().nextInt(1 << 32).toRadixString(16);
    return '$time${random.padLeft(8, '0')}';
  }

  String _join(String dir, String name) {
    if (dir.endsWith('/') || dir.endsWith('\\')) return '$dir$name';
    return '$dir${Platform.pathSeparator}$name';
  }

  File get _metadataFile => File(_join(directory.path, metadataFileName));

  String pathFor(KeystoreMetadata metadata) =>
      _join(directory.path, metadata.fileName);

  String _validateAlias(String alias) {
    final trimmed = alias.trim();
    if (!_aliasPattern.hasMatch(trimmed)) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore alias must be 1 to 64 letters, digits, dots, dashes or underscores',
      );
    }
    return trimmed;
  }

  void _validatePassword(String password, String label) {
    if (password.isEmpty ||
        password.contains('\u0000') ||
        password.length < 6) {
      throw ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore $label must be at least 6 characters',
      );
    }
  }

  Future<List<KeystoreMetadata>> listKeystores() async {
    final file = _metadataFile;
    if (!await file.exists()) return const [];
    final raw = await file.readAsString();
    if (raw.trim().isEmpty) return const [];
    dynamic decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore metadata file is not valid JSON',
      );
    }
    if (decoded is! List) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore metadata file is not a list',
      );
    }
    return decoded.map(KeystoreMetadata.fromJson).toList(growable: false);
  }

  Future<void> _saveAll(List<KeystoreMetadata> entries) async {
    await directory.create(recursive: true);
    final file = _metadataFile;
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      const JsonEncoder.withIndent(
        '  ',
      ).convert(entries.map((e) => e.toJson()).toList()),
    );
    await temp.rename(file.path);
  }

  Future<KeystoreMetadata> importKeystore({
    required String sourcePath,
    required String alias,
    String? displayName,
  }) async {
    final validAlias = _validateAlias(alias);
    if (sourcePath.isEmpty || sourcePath.contains('\u0000')) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Invalid keystore path',
      );
    }
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore file not found: $sourcePath',
      );
    }
    final lower = sourcePath.toLowerCase();
    final extension = supportedExtensions.where(lower.endsWith).firstOrNull;
    if (extension == null) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Unsupported keystore file type',
      );
    }
    final entries = (await listKeystores()).toList();
    if (entries.any((e) => e.alias == validAlias)) {
      throw ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'A saved keystore already uses alias "$validAlias"',
      );
    }
    final id = _newId();
    final fileName = 'keystore-$id$extension';
    await directory.create(recursive: true);
    final destination = File(_join(directory.path, fileName));
    final bytes = await source.readAsBytes();
    await destination.writeAsBytes(bytes, flush: true);
    final metadata = KeystoreMetadata(
      id: id,
      fileName: fileName,
      alias: validAlias,
      kind: KeystoreKind.imported,
      createdAt: _now(),
      displayName: displayName ?? _baseName(sourcePath),
    );
    entries.add(metadata);
    await _saveAll(entries);
    AppLogger.info('Imported keystore ${metadata.id}');
    return metadata;
  }

  Future<({KeystoreMetadata metadata, KeystoreCredentials credentials})>
  generateDebugKeystore({
    String alias = defaultDebugKeyAlias,
    String password = defaultDebugKeystorePassword,
    String storeType = 'PKCS12',
  }) async {
    final validAlias = _validateAlias(alias);
    _validatePassword(password, 'password');
    final keytool = _resolveKeytool();
    if (keytool == null) {
      throw ToolNotFoundException(
        'keytool is required to generate a keystore',
        missingTools: const ['keytool'],
      );
    }
    final upperType = storeType.toUpperCase();
    final extension = upperType == 'JKS' ? '.jks' : '.p12';
    final id = _newId();
    final fileName = 'debug-$id$extension';
    await directory.create(recursive: true);
    final path = _join(directory.path, fileName);
    final args = <String>[
      '-genkeypair',
      '-keystore',
      path,
      '-storetype',
      storeType,
      '-storepass',
      password,
      '-keypass',
      password,
      '-alias',
      validAlias,
      '-keyalg',
      'RSA',
      '-keysize',
      '2048',
      '-validity',
      '10000',
      '-dname',
      'CN=Obtainium Nexus Debug, O=Obtainium Nexus, C=US',
    ];
    ConversionProcessResult result;
    try {
      result = await _runner(keytool, args);
    } on ProcessException catch (e) {
      throw ToolNotFoundException(
        'Could not start keytool: ${e.message}',
        missingTools: const ['keytool'],
      );
    }
    if (result.exitCode != 0) {
      final detail = redactSecrets(
        '${result.stderr}\n${result.stdout}'.trim(),
        [password],
      );
      AppLogger.warn(
        'Debug keystore generation failed (keytool exit ${result.exitCode})',
      );
      throw ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Failed to generate debug keystore',
        detail: detail,
      );
    }
    if (!await File(path).exists()) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'keytool reported success but no keystore file was created',
      );
    }
    final metadata = KeystoreMetadata(
      id: id,
      fileName: fileName,
      alias: validAlias,
      kind: KeystoreKind.generatedDebug,
      createdAt: _now(),
      displayName: 'Debug keystore',
    );
    final entries = (await listKeystores()).toList()..add(metadata);
    await _saveAll(entries);
    AppLogger.info('Generated debug keystore ${metadata.id}');
    return (
      metadata: metadata,
      credentials: KeystoreCredentials(
        path: path,
        alias: validAlias,
        storePassword: password,
      ),
    );
  }

  Future<KeystoreMetadata?> findReusableDebugKeystore({
    String alias = defaultDebugKeyAlias,
  }) async {
    final entries = await listKeystores();
    for (final entry in entries.reversed) {
      if (entry.kind != KeystoreKind.generatedDebug) continue;
      if (entry.alias != alias) continue;
      if (await File(pathFor(entry)).exists()) return entry;
    }
    return null;
  }

  Future<bool> verifyCredentials(KeystoreCredentials credentials) async {
    if (credentials.path.isEmpty || credentials.path.contains('\u0000')) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Invalid keystore path',
      );
    }
    _validateAlias(credentials.alias);
    _validatePassword(credentials.storePassword, 'password');
    if (!await File(credentials.path).exists()) {
      throw ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore file not found: ${credentials.path}',
      );
    }
    final keytool = _resolveKeytool();
    if (keytool == null) {
      throw ToolNotFoundException(
        'keytool is required to verify a keystore',
        missingTools: const ['keytool'],
      );
    }
    final args = <String>[
      '-list',
      '-keystore',
      credentials.path,
      '-storepass',
      credentials.storePassword,
      '-alias',
      credentials.alias,
    ];
    try {
      final result = await _runner(keytool, args);
      return result.exitCode == 0;
    } on ProcessException catch (e) {
      throw ToolNotFoundException(
        'Could not start keytool: ${e.message}',
        missingTools: const ['keytool'],
      );
    }
  }

  Future<void> removeKeystore(String id) async {
    final entries = (await listKeystores()).toList();
    final index = entries.indexWhere((e) => e.id == id);
    if (index < 0) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore not found',
      );
    }
    final removed = entries.removeAt(index);
    final file = File(pathFor(removed));
    if (await file.exists()) {
      await file.delete();
    }
    await _saveAll(entries);
  }

  String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized.split('/');
    return parts.isEmpty ? path : parts.last;
  }
}
