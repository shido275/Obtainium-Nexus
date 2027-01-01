import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/aab/aab_bundle_config.dart';
import 'package:obtainium/nexus/aab/aab_converter.dart';
import 'package:obtainium/nexus/aab/aab_install_service.dart';
import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/aab/aab_proto.dart';
import 'package:obtainium/nexus/aab/aab_signing.dart';
import 'package:obtainium/nexus/convert/zip_bundle.dart';
import 'package:obtainium/utils/android_binary_xml.dart';

const String _androidNs = 'http://schemas.android.com/apk/res/android';
const String _distNs = 'http://schemas.android.com/apk/distribution';

List<int> _varint(int value) {
  var remaining = value;
  final out = <int>[];
  while (remaining >= 0x80) {
    out.add((remaining & 0x7f) | 0x80);
    remaining >>= 7;
  }
  out.add(remaining);
  return out;
}

List<int> _key(int field, int wire) => _varint((field << 3) | wire);

List<int> _vField(int field, int value) => [
  ..._key(field, 0),
  ..._varint(value),
];

List<int> _bField(int field, List<int> bytes) => [
  ..._key(field, 2),
  ..._varint(bytes.length),
  ...bytes,
];

List<int> _sField(int field, String value) =>
    _bField(field, utf8.encode(value));

List<int> _itemDecimal(int value) => _bField(7, _vField(6, value));

List<int> _itemString(String value) => _bField(2, _sField(1, value));

List<int> _itemReference(int id) => _bField(1, _vField(2, id));

List<int> _itemBool(bool value) => _bField(7, _vField(8, value ? 1 : 0));

List<int> _itemFile(String path, {int type = 3}) =>
    _bField(5, [..._sField(1, path), ..._vField(2, type)]);

List<int> _itemStyled(String value, List<(String, int, int)> spans) {
  final styled = <int>[..._sField(1, value)];
  for (final (tag, first, last) in spans) {
    styled.addAll(
      _bField(2, [
        ..._sField(1, tag),
        ..._vField(2, first),
        ..._vField(3, last),
      ]),
    );
  }
  return _bField(4, styled);
}

class _Attr {
  final String name;
  final String value;
  final int id;
  final String ns;
  final List<int>? compiled;

  const _Attr(
    this.name, {
    this.value = '',
    this.id = 0,
    this.ns = '',
    this.compiled,
  });

  factory _Attr.androidItem(
    String name,
    int id,
    List<int> item, {
    String value = '',
  }) => _Attr(name, value: value, id: id, ns: _androidNs, compiled: item);

  List<int> toBytes() {
    final out = <int>[];
    if (ns.isNotEmpty) out.addAll(_sField(1, ns));
    out.addAll(_sField(2, name));
    if (value.isNotEmpty) out.addAll(_sField(3, value));
    if (id != 0) out.addAll(_vField(5, id));
    final item = compiled;
    if (item != null) out.addAll(_bField(6, item));
    return out;
  }
}

class _El {
  final String name;
  final String ns;
  final List<_Attr> attrs;
  final List<Object> children;
  final List<(String, String)> namespaces;

  _El(
    this.name, {
    this.ns = '',
    List<_Attr>? attrs,
    List<Object>? children,
    List<(String, String)>? namespaces,
  }) : attrs = attrs ?? [],
       children = children ?? [],
       namespaces = namespaces ?? [];

  List<int> toNodeBytes() {
    final element = <int>[];
    for (final (prefix, uri) in namespaces) {
      element.addAll(_bField(1, [..._sField(1, prefix), ..._sField(2, uri)]));
    }
    if (ns.isNotEmpty) element.addAll(_sField(2, ns));
    element.addAll(_sField(3, name));
    for (final attr in attrs) {
      element.addAll(_bField(4, attr.toBytes()));
    }
    for (final child in children) {
      if (child is _El) {
        element.addAll(_bField(5, child.toNodeBytes()));
      } else if (child is String) {
        element.addAll(_bField(5, _sField(2, child)));
      }
    }
    return [..._bField(1, element), ..._bField(3, _vField(1, 7))];
  }
}

class _Cv {
  final List<int> config;
  final List<int> item;

  const _Cv(this.config, this.item);
}

class _EntryDef {
  final int id;
  final String name;
  final List<_Cv> values;
  final bool isPublic;

  const _EntryDef(this.id, this.name, this.values, {this.isPublic = false});
}

class _TypeDef {
  final int id;
  final String name;
  final List<_EntryDef> entries;

  const _TypeDef(this.id, this.name, this.entries);
}

class _PkgDef {
  final int id;
  final String name;
  final List<_TypeDef> types;

  const _PkgDef(this.id, this.name, this.types);
}

List<int> _entryBytes(_EntryDef entry) {
  final out = <int>[
    ..._bField(1, _vField(1, entry.id)),
    ..._sField(2, entry.name),
  ];
  if (entry.isPublic) out.addAll(_bField(3, _vField(1, 2)));
  for (final value in entry.values) {
    final itemValue = _bField(4, value.item);
    final configValue = [..._bField(1, value.config), ..._bField(2, itemValue)];
    out.addAll(_bField(6, configValue));
  }
  return out;
}

List<int> _tableBytes(List<_PkgDef> packages) {
  final out = <int>[];
  for (final pkg in packages) {
    final package = <int>[
      ..._bField(1, _vField(1, pkg.id)),
      ..._sField(2, pkg.name),
    ];
    for (final type in pkg.types) {
      final typeBytes = <int>[
        ..._bField(1, _vField(1, type.id)),
        ..._sField(2, type.name),
      ];
      for (final entry in type.entries) {
        typeBytes.addAll(_bField(3, _entryBytes(entry)));
      }
      package.addAll(_bField(3, typeBytes));
    }
    out.addAll(_bField(2, package));
  }
  return out;
}

List<int> _bundleConfigPb({
  String version = '1.18.3',
  int type = 0,
  bool addsLocales = true,
  int sparseMode = 2,
  bool? storeNative,
  int? nativeAlignment,
  bool? storeDex,
  int dexMode = 2,
  List<String> storedGlobs = const [],
  int? assetPackMode,
}) {
  final out = <int>[];
  if (version.isNotEmpty) out.addAll(_bField(1, _sField(2, version)));
  final optimizations = <int>[];
  if (storeNative != null || nativeAlignment != null) {
    final nativeLibraries = <int>[];
    if (storeNative != null) {
      nativeLibraries.addAll(_vField(1, storeNative ? 1 : 0));
    }
    if (nativeAlignment != null) {
      nativeLibraries.addAll(_vField(2, nativeAlignment));
    }
    optimizations.addAll(_bField(2, nativeLibraries));
  }
  if (storeDex != null) {
    optimizations.addAll(
      _bField(3, [..._vField(1, storeDex ? 1 : 0), ..._vField(2, dexMode)]),
    );
  }
  if (sparseMode != 0) {
    optimizations.addAll(_bField(5, _vField(1, sparseMode)));
  }
  if (optimizations.isNotEmpty) out.addAll(_bField(2, optimizations));
  if (storedGlobs.isNotEmpty || assetPackMode != null) {
    final compression = <int>[];
    for (final glob in storedGlobs) {
      compression.addAll(_sField(1, glob));
    }
    if (assetPackMode != null) compression.addAll(_vField(2, assetPackMode));
    out.addAll(_bField(3, compression));
  }
  if (type != 0) out.addAll(_vField(8, type));
  if (addsLocales) out.addAll(_bField(9, _vField(1, 1)));
  return out;
}

List<int> _baseManifest({
  int minSdk = 24,
  int targetSdk = 34,
  String versionName = '1.2.3',
  int versionCode = 42,
}) => _El(
  'manifest',
  namespaces: const [('android', _androidNs)],
  attrs: [
    const _Attr('package', value: 'com.example.aabtest'),
    _Attr.androidItem(
      'versionCode',
      0x0101021b,
      _itemDecimal(42),
      value: '$versionCode',
    ),
    _Attr.androidItem(
      'versionName',
      0x0101021c,
      _itemString(versionName),
      value: versionName,
    ),
  ],
  children: [
    _El(
      'uses-sdk',
      attrs: [
        _Attr.androidItem(
          'minSdkVersion',
          0x0101020c,
          _itemDecimal(minSdk),
          value: '$minSdk',
        ),
        _Attr.androidItem(
          'targetSdkVersion',
          0x01010270,
          _itemDecimal(targetSdk),
          value: '$targetSdk',
        ),
      ],
    ),
    _El(
      'application',
      attrs: [
        _Attr.androidItem(
          'label',
          0x01010001,
          _itemReference(0x7f010000),
          value: '@string/app_name',
        ),
      ],
      children: [
        _El(
          'activity',
          attrs: [
            _Attr.androidItem(
              'name',
              0x01010003,
              _itemString('com.example.aabtest.MainActivity'),
              value: 'com.example.aabtest.MainActivity',
            ),
          ],
        ),
      ],
    ),
  ],
).toNodeBytes();

List<int> _featureManifest() => _El(
  'manifest',
  namespaces: const [('android', _androidNs)],
  attrs: const [
    _Attr('package', value: 'com.example.aabtest'),
    _Attr('split', value: 'feature'),
  ],
  children: [
    _El(
      'uses-sdk',
      attrs: [
        _Attr.androidItem(
          'minSdkVersion',
          0x0101020c,
          _itemDecimal(24),
          value: '24',
        ),
      ],
    ),
    _El(
      'application',
      children: [
        _El(
          'meta-data',
          attrs: [
            _Attr.androidItem(
              'name',
              0x01010003,
              _itemString('split'),
              value: 'split',
            ),
            _Attr.androidItem(
              'value',
              0x01010024,
              _itemString('feature'),
              value: 'feature',
            ),
          ],
        ),
      ],
    ),
  ],
).toNodeBytes();

List<int> _onDemandManifest() => _El(
  'manifest',
  namespaces: const [('android', _androidNs)],
  attrs: const [_Attr('package', value: 'com.example.aabtest')],
  children: [
    _El('module', attrs: const [_Attr('onDemand', value: 'true')]),
    _El('application'),
  ],
).toNodeBytes();

List<int> _assetPackManifest() => _El(
  'manifest',
  namespaces: const [('android', _androidNs), ('dist', _distNs)],
  attrs: const [_Attr('package', value: 'com.example.aabtest')],
  children: [
    _El(
      'module',
      ns: _distNs,
      attrs: const [_Attr('type', value: 'asset-pack', ns: _distNs)],
    ),
    _El(
      'application',
      attrs: [
        _Attr.androidItem(
          'hasCode',
          0x0101000c,
          _itemBool(true),
          value: 'true',
        ),
      ],
    ),
  ],
).toNodeBytes();

List<int> _resourcesTable() => _tableBytes([
  _PkgDef(0x7f, 'com.example.aabtest', [
    _TypeDef(1, 'string', [
      _EntryDef(0, 'app_name', [
        _Cv(const [], _itemString('AAB Test')),
        _Cv(_sField(3, 'es'), _itemString('Prueba AAB')),
      ], isPublic: true),
      _EntryDef(1, 'styled_text', [
        _Cv(const [], _itemStyled('Bold move', const [('b', 0, 3)])),
      ]),
      _EntryDef(2, 'emoji_text', [_Cv(const [], _itemString('Hi \u{1F600}'))]),
      _EntryDef(3, 'title', [_Cv(const [], _itemString('Base title'))]),
    ]),
    _TypeDef(2, 'xml', [
      _EntryDef(0, 'sample', [
        _Cv(const [], _itemFile('res/xml/sample.xml', type: 3)),
      ]),
    ]),
  ]),
]);

List<int> _featureResources() => _tableBytes([
  _PkgDef(0x82, 'com.example.aabtest.feature', [
    _TypeDef(1, 'string', [
      _EntryDef(0, 'feature_title', [
        _Cv(const [], _itemString('Feature title')),
        _Cv(_sField(3, 'fr'), _itemString('Titre fonctionnalite')),
      ]),
    ]),
  ]),
]);

List<int> _sampleXmlFile() => _El(
  'sample-root',
  attrs: const [_Attr('kind', value: 'demo')],
  children: [
    '  hello  ',
    _El('item', attrs: const [_Attr('n', value: '1')]),
  ],
).toNodeBytes();

Uint8List _bytes(String text) => Uint8List.fromList(utf8.encode(text));

ZipEntryData _entry(String name, List<int> bytes) =>
    ZipEntryData(name, Uint8List.fromList(bytes));

List<ZipEntryData> _fixtureEntries({
  List<int>? bundleConfig,
  int minSdk = 24,
  int targetSdk = 34,
  String baseAbi = 'arm64-v8a',
  bool includeRuntimeSdk = false,
  bool includeTable = true,
  bool includeBase = true,
  bool includeFeature = true,
}) {
  final entries = <ZipEntryData>[
    _entry(
      'BundleConfig.pb',
      bundleConfig ??
          _bundleConfigPb(
            nativeAlignment: 3,
            storeNative: true,
            storedGlobs: ['**/*.png'],
          ),
    ),
    _entry(
      'BUNDLE-METADATA/com.android.tools.build.profiles/baseline.prof',
      utf8.encode('profile-data'),
    ),
  ];
  if (includeBase) {
    entries.addAll([
      _entry(
        'base/manifest/AndroidManifest.xml',
        _baseManifest(minSdk: minSdk, targetSdk: targetSdk),
      ),
      if (includeTable) _entry('base/resources.pb', _resourcesTable()),
      _entry('base/res/xml/sample.xml', _sampleXmlFile()),
      _entry('base/res/raw/data.bin', utf8.encode('raw-data ' * 20)),
      _entry('base/dex/classes.dex', utf8.encode('dex\n' * 60)),
      _entry('base/lib/$baseAbi/libfoo.so', utf8.encode('libfoo ' * 30)),
      _entry('base/lib/armeabi-v7a/libfoo.so', utf8.encode('libbar ' * 30)),
      _entry('base/assets/hello.txt', utf8.encode('hello base')),
      _entry(
        'base/assets/textures#tcf_etc2/tile.png',
        utf8.encode('etc2-tile'),
      ),
      _entry(
        'base/assets/textures#tcf_astc/tile.png',
        utf8.encode('astc-tile'),
      ),
      _entry('base/assets/textures/tile.png', utf8.encode('plain-tile')),
      _entry('base/root/extra.txt', utf8.encode('root extra')),
    ]);
    if (includeRuntimeSdk) {
      entries.add(_entry('base/runtime_enabled_sdk_config.pb', [1, 2, 3]));
    }
  }
  if (includeFeature) {
    entries.addAll([
      _entry('feature/manifest/AndroidManifest.xml', _featureManifest()),
      _entry('feature/resources.pb', _featureResources()),
      _entry('feature/dex/classes.dex', utf8.encode('feature-dex' * 20)),
      _entry('feature/lib/arm64-v8a/libfeat.so', [9, 9, 9, 9]),
      _entry('feature/assets/feature.txt', utf8.encode('feature asset')),
      _entry('ondemand/manifest/AndroidManifest.xml', _onDemandManifest()),
      _entry('ondemand/dex/classes.dex', utf8.encode('ondemand-dex')),
      _entry('pack/manifest/AndroidManifest.xml', _assetPackManifest()),
      _entry('pack/assets/pack.txt', utf8.encode('pack asset ' * 8)),
    ]);
  }
  return entries;
}

List<ZipEntryData> _replace(
  List<ZipEntryData> entries,
  String name,
  List<int> bytes,
) => [
  for (final entry in entries)
    if (entry.name == name) _entry(name, bytes) else entry,
];

List<ZipEntryData> _without(List<ZipEntryData> entries, String name) =>
    entries.where((entry) => entry.name != name).toList();

Uint8List _aab(List<ZipEntryData> entries) => SafeZip.encode(entries);

class _ZipEntry {
  final String name;
  final int method;
  final int flags;
  final int localOffset;
  final int dataOffset;
  final Uint8List bytes;

  const _ZipEntry({
    required this.name,
    required this.method,
    required this.flags,
    required this.localOffset,
    required this.dataOffset,
    required this.bytes,
  });
}

int _u16(Uint8List data, int at) => data[at] | (data[at + 1] << 8);

int _u32(Uint8List data, int at) =>
    data[at] |
    (data[at + 1] << 8) |
    (data[at + 2] << 16) |
    (data[at + 3] << 24);

int _u64(Uint8List data, int at) =>
    _u32(data, at) + _u32(data, at + 4) * 0x100000000;

Map<String, _ZipEntry> _readZip(Uint8List apk) {
  var eocd = -1;
  for (var at = apk.length - 22; at >= 0; at--) {
    if (_u32(apk, at) == 0x06054b50) {
      eocd = at;
      break;
    }
  }
  expect(eocd, greaterThanOrEqualTo(0));
  final count = _u16(apk, eocd + 10);
  final cdSize = _u32(apk, eocd + 12);
  final cdOffset = _u32(apk, eocd + 16);
  var at = cdOffset;
  final result = <String, _ZipEntry>{};
  for (var i = 0; i < count; i++) {
    expect(_u32(apk, at), 0x02014b50);
    final flags = _u16(apk, at + 8);
    final method = _u16(apk, at + 10);
    final crc = _u32(apk, at + 16);
    final compressedSize = _u32(apk, at + 20);
    final size = _u32(apk, at + 24);
    final nameLength = _u16(apk, at + 28);
    final extraLength = _u16(apk, at + 30);
    final commentLength = _u16(apk, at + 32);
    final localOffset = _u32(apk, at + 42);
    final name = utf8.decode(apk.sublist(at + 46, at + 46 + nameLength));
    expect(_u32(apk, localOffset), 0x04034b50);
    final localNameLength = _u16(apk, localOffset + 26);
    final localExtraLength = _u16(apk, localOffset + 28);
    final dataOffset = localOffset + 30 + localNameLength + localExtraLength;
    final rawData = apk.sublist(dataOffset, dataOffset + compressedSize);
    final Uint8List bytes;
    if (method == 0) {
      bytes = Uint8List.fromList(rawData);
    } else if (method == 8) {
      bytes = Uint8List.fromList(ZLibCodec(raw: true).decode(rawData));
    } else {
      fail('Unexpected compression method $method for $name');
    }
    expect(bytes.length, size);
    expect(getCrc32(bytes), crc);
    result[name] = _ZipEntry(
      name: name,
      method: method,
      flags: flags,
      localOffset: localOffset,
      dataOffset: dataOffset,
      bytes: bytes,
    );
    at += 46 + nameLength + extraLength + commentLength;
  }
  expect(at, cdOffset + cdSize);
  expect(count, _u16(apk, eocd + 8));
  return result;
}

class _Reader {
  final List<int> bytes;
  int position = 0;

  _Reader(this.bytes);

  int u32() {
    final value =
        bytes[position] |
        (bytes[position + 1] << 8) |
        (bytes[position + 2] << 16) |
        (bytes[position + 3] << 24);
    position += 4;
    return value;
  }

  Uint8List sized() {
    final length = u32();
    final out = Uint8List.fromList(bytes.sublist(position, position + length));
    position += length;
    return out;
  }

  bool get isAtEnd => position == bytes.length;
}

List<int> _digestBytes(List<int> bytes) {
  final prefix = [0xa5, ..._u32le(bytes.length)];
  return sha256.convert([...prefix, ...bytes]).bytes;
}

List<int> _u32le(int value) => [
  value & 0xff,
  (value >> 8) & 0xff,
  (value >> 16) & 0xff,
  (value >> 24) & 0xff,
];

void _verifyApkV2(Uint8List apk, AabSigningIdentity identity) {
  final eocd = apk.length - 22;
  expect(_u32(apk, eocd), 0x06054b50);
  expect(_u16(apk, eocd + 20), 0);
  final cdSize = _u32(apk, eocd + 12);
  final cdOffset = _u32(apk, eocd + 16);
  expect(
    ascii.decode(apk.sublist(cdOffset - 16, cdOffset)),
    'APK Sig Block 42',
  );
  final footerSize = _u64(apk, cdOffset - 24);
  final blockStart = cdOffset - (8 + footerSize);
  expect(blockStart, greaterThan(0));
  expect(_u64(apk, blockStart), footerSize);
  final pairSize = _u64(apk, blockStart + 8);
  expect(pairSize, greaterThan(0));
  expect(_u32(apk, blockStart + 16), 0x7109871a);
  expect(_u64(apk, cdOffset - 24), footerSize);
  final value = apk.sublist(blockStart + 20, blockStart + 20 + pairSize - 4);

  final outer = _Reader(value);
  final outerContent = _Reader(outer.sized());
  final signer = _Reader(outerContent.sized());
  expect(outer.isAtEnd, isTrue);
  expect(outerContent.isAtEnd, isTrue);
  final signedData = signer.sized();
  final signaturesField = signer.sized();
  final publicKey = signer.sized();
  expect(signer.isAtEnd, isTrue);

  final signedDataReader = _Reader(signedData);
  final digestsField = _Reader(signedDataReader.sized());
  final digestRecord = _Reader(digestsField.sized());
  expect(digestRecord.u32(), 0x0103);
  final expectedDigest = digestRecord.sized();
  expect(digestRecord.isAtEnd, isTrue);
  expect(digestsField.isAtEnd, isTrue);
  final certsField = _Reader(signedDataReader.sized());
  final cert = certsField.sized();
  expect(certsField.isAtEnd, isTrue);
  final attributes = signedDataReader.sized();
  expect(attributes, isEmpty);
  expect(signedDataReader.isAtEnd, isTrue);

  final signatureSequence = _Reader(signaturesField);
  final signatureRecord = _Reader(signatureSequence.sized());
  expect(signatureRecord.u32(), 0x0103);
  final signature = signatureRecord.sized();
  expect(signatureRecord.isAtEnd, isTrue);
  expect(signatureSequence.isAtEnd, isTrue);

  expect(cert, identity.certificateDer);
  expect(publicKey, identity.signer.publicKeyDer);

  final chunkDigests = <List<int>>[];
  void addChunks(Uint8List section) {
    for (var at = 0; at < section.length; at += 1 << 20) {
      final end = min(at + (1 << 20), section.length);
      chunkDigests.add(_digestBytes(section.sublist(at, end)));
    }
  }

  addChunks(Uint8List.sublistView(apk, 0, blockStart));
  addChunks(Uint8List.sublistView(apk, cdOffset, cdOffset + cdSize));
  final unsignedEnd = Uint8List.fromList(apk.sublist(eocd, eocd + 22));
  final offsetBytes = _u32le(blockStart);
  unsignedEnd.setRange(16, 20, offsetBytes);
  addChunks(unsignedEnd);

  final top = sha256.convert([
    0x5a,
    ..._u32le(chunkDigests.length),
    for (final digest in chunkDigests) ...digest,
  ]).bytes;
  expect(expectedDigest, top);

  const digestInfo = [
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
  final signedDigest = sha256.convert(signedData).bytes;
  final keyBytes = (identity.key.bits + 7) ~/ 8;
  final encoded = Uint8List(keyBytes);
  encoded[0] = 0x00;
  encoded[1] = 0x01;
  final padding = keyBytes - digestInfo.length - signedDigest.length - 3;
  encoded.fillRange(2, 2 + padding, 0xff);
  encoded[2 + padding] = 0x00;
  encoded.setRange(3 + padding, 3 + padding + digestInfo.length, digestInfo);
  encoded.setRange(3 + padding + digestInfo.length, keyBytes, signedDigest);
  final recovered = bigIntToFixedBytes(
    bytesToBigInt(
      signature,
    ).modPow(identity.key.exponent, identity.key.modulus),
    keyBytes,
  );
  expect(recovered, encoded);
}

String _utf16leText(Uint8List bytes) {
  final units = <int>[];
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    units.add(bytes[i] | (bytes[i + 1] << 8));
  }
  return String.fromCharCodes(units);
}

void main() {
  late Directory tempDir;
  late AabSigningIdentity identity;

  setUpAll(() {
    tempDir = Directory.systemTemp.createTempSync('nexus_aab_test_');
    identity = loadOrCreateAabIdentity(
      File('${tempDir.path}/signer.json'),
      bits: 1024,
    ).identity;
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('signing identity', () {
    test('saves and reloads the same key and certificate', () {
      final file = File('${tempDir.path}/persist/signer.json');
      final now = DateTime.utc(2026, 1, 2, 3, 4, 5);
      final first = loadOrCreateAabIdentity(file, bits: 1024, now: now);
      expect(first.regenerated, isTrue);
      expect(file.existsSync(), isTrue);
      final second = loadOrCreateAabIdentity(file, bits: 1024);
      expect(second.regenerated, isFalse);
      expect(second.identity.key.modulus, first.identity.key.modulus);
      expect(
        second.identity.key.privateExponent,
        first.identity.key.privateExponent,
      );
      expect(second.identity.certificateDer, first.identity.certificateDer);
      expect(first.identity.certificateDer[0], 0x30);
    });

    test('replaces a damaged key file', () {
      final file = File('${tempDir.path}/damaged/signer.json')
        ..createSync(recursive: true)
        ..writeAsStringSync('not json');
      final result = loadOrCreateAabIdentity(file, bits: 1024);
      expect(result.regenerated, isTrue);
      expect(result.identity.key.bits, 1024);
      expect(tryLoadAabIdentity(file), isNotNull);
    });
  });

  group('bundle config and asset targeting', () {
    test('stored paths use globs, exact names and old extensions', () {
      final config = BundleConfig(
        ProtoMessage(
          Uint8List.fromList(
            _bundleConfigPb(storedGlobs: ['**/*.png', 'assets/exact.dat']),
          ),
        ),
      );
      expect(config.storesPath('res/raw/a.png'), isTrue);
      expect(config.storesPath('assets/exact.dat'), isTrue);
      expect(config.storesPath('assets/a.png'), isTrue);
      expect(config.storesPath('assets/a.jpg'), isFalse);
      expect(config.storesPath('res/raw/a.txt'), isFalse);
      final old = BundleConfig(
        ProtoMessage(Uint8List.fromList(_bundleConfigPb(version: '0.2.0'))),
      );
      expect(old.storesPath('a.png'), isTrue);
      expect(old.storesPath('a.txt'), isFalse);
    });

    test('texture targeting picks the best supported folder', () {
      final config = BundleConfig(
        ProtoMessage(Uint8List.fromList(_bundleConfigPb())),
      );
      final paths = [
        'assets/textures#tcf_astc/tile.png',
        'assets/textures#tcf_etc2/tile.png',
        'assets/textures/tile.png',
        'assets/plain/file.txt',
      ];
      final etc2 = TargetedFolders(
        paths,
        config,
        const AabDeviceProfile(
          sdk: 34,
          abis: ['arm64-v8a'],
          textureFormats: ['etc2', 'etc1'],
        ),
      );
      expect(
        etc2.pathInApk('assets/textures#tcf_etc2/tile.png'),
        'assets/textures#tcf_etc2/tile.png',
      );
      expect(etc2.pathInApk('assets/textures#tcf_astc/tile.png'), isNull);
      expect(etc2.pathInApk('assets/textures/tile.png'), isNull);
      expect(etc2.pathInApk('assets/plain/file.txt'), 'assets/plain/file.txt');

      final plain = TargetedFolders(
        paths,
        config,
        const AabDeviceProfile(
          sdk: 34,
          abis: ['arm64-v8a'],
          textureFormats: [],
        ),
      );
      expect(plain.pathInApk('assets/textures#tcf_etc2/tile.png'), isNull);
      expect(plain.pathInApk('assets/textures#tcf_astc/tile.png'), isNull);
      expect(
        plain.pathInApk('assets/textures/tile.png'),
        'assets/textures/tile.png',
      );
    });
  });

  group('inspection and conversion', () {
    test('inspects package, versions and modules', () {
      final aabFile = File('${tempDir.path}/app.aab')
        ..writeAsBytesSync(_aab(_fixtureEntries()));
      final info = inspectAabBundle(aabFile.path);
      expect(info.fileName, 'app.aab');
      expect(info.packageName, 'com.example.aabtest');
      expect(info.versionCode, 42);
      expect(info.versionName, '1.2.3');
      expect(info.minSdk, 24);
      expect(info.targetSdk, 34);
      expect(info.sizeBytes, aabFile.lengthSync());
      expect(
        info.modules.map((m) => m.name),
        containsAll(['base', 'feature', 'pack']),
      );
      final base = info.modules.firstWhere((m) => m.isBase);
      expect(base.name, 'base');
      expect(base.abis, ['arm64-v8a', 'armeabi-v7a']);
      final pack = info.modules.firstWhere((m) => m.name == 'pack');
      expect(pack.isAssetPack, isTrue);
      expect(info.abis, containsAll(['arm64-v8a', 'armeabi-v7a']));
    });

    test('builds signed APKs for base, feature and asset pack', () {
      final aabFile = File('${tempDir.path}/full.aab')
        ..writeAsBytesSync(_aab(_fixtureEntries()));
      final outDir = '${tempDir.path}/full-out';
      final stages = <AabStage>[];
      final result = convertAabToApks(
        inputPath: aabFile.path,
        outputDir: outDir,
        device: const AabDeviceProfile(sdk: 34, abis: ['arm64-v8a']),
        identity: identity,
        onProgress: (stage, detail) => stages.add(stage),
      );
      expect(result.packageName, 'com.example.aabtest');
      expect(result.outputs.map((o) => o.moduleName).toList(), [
        'base',
        'feature',
        'pack',
      ]);
      expect(result.outputs.first.isBase, isTrue);
      expect(result.outputs.map((o) => o.path), [
        '$outDir/base.apk',
        '$outDir/feature.apk',
        '$outDir/pack.apk',
      ]);
      expect(Directory(outDir).listSync().whereType<File>().length, 3);
      expect(stages, contains(AabStage.completed));
      for (final output in result.outputs) {
        final bytes = File(output.path).readAsBytesSync();
        expect(output.sizeBytes, bytes.length);
        _verifyApkV2(bytes, identity);
      }

      final baseApk = File('$outDir/base.apk').readAsBytesSync();
      final baseEntries = _readZip(baseApk);
      expect(
        baseEntries.keys,
        containsAll([
          'AndroidManifest.xml',
          'resources.arsc',
          'classes.dex',
          'res/xml/sample.xml',
          'res/xml/splits0.xml',
          'res/xml/locales_config.xml',
          'res/raw/data.bin',
          'assets/hello.txt',
          'assets/dexopt/baseline.prof',
          'extra.txt',
          'lib/arm64-v8a/libfoo.so',
        ]),
      );
      expect(baseEntries.containsKey('lib/armeabi-v7a/libfoo.so'), isFalse);
      expect(
        baseEntries['lib/arm64-v8a/libfoo.so']!.bytes,
        utf8.encode('libfoo ' * 30),
      );
      expect(baseEntries['classes.dex']!.method, 0);
      expect(baseEntries['resources.arsc']!.method, 0);
      expect(baseEntries['resources.arsc']!.dataOffset % 4, 0);
      expect(baseEntries['lib/arm64-v8a/libfoo.so']!.method, 0);
      expect(baseEntries['lib/arm64-v8a/libfoo.so']!.dataOffset % 65536, 0);
      expect(
        baseEntries['assets/textures#tcf_etc2/tile.png']!.flags & 0x800,
        0x800,
      );
      expect(baseEntries['assets/textures#tcf_etc2/tile.png']!.method, 0);
      expect(
        baseEntries.containsKey('assets/textures#tcf_astc/tile.png'),
        isFalse,
      );
      expect(baseEntries.containsKey('assets/textures/tile.png'), isFalse);
      expect(baseEntries['res/xml/sample.xml']!.bytes[0], 0x03);
      expect(baseEntries['res/raw/data.bin']!.method, 8);
      expect(baseEntries['assets/hello.txt']!.bytes, utf8.encode('hello base'));

      final manifest = parseAndroidManifest(
        baseEntries['AndroidManifest.xml']!.bytes,
      );
      expect(manifest.packageName, 'com.example.aabtest');
      expect(manifest.versionCode, 42);
      expect(manifest.versionName, '1.2.3');

      final arsc = baseEntries['resources.arsc']!.bytes;
      expect(_u16(arsc, 0), 0x0002);
      expect(_u32(arsc, 4), arsc.length);
      expect(_u32(arsc, 8), 1);
      expect(_u16(arsc, 12), 0x0001);
      final packageStart = 12 + _u32(arsc, 12 + 4);
      expect(_u16(arsc, packageStart), 0x0200);
      expect(_u32(arsc, packageStart + 8), 0x7f);
      final packageNameUnits = [
        for (var i = 0; i < 127; i++) _u16(arsc, packageStart + 12 + i * 2),
      ];
      final nameLength = packageNameUnits.indexOf(0);
      final arscName = String.fromCharCodes(
        packageNameUnits.sublist(0, nameLength),
      );
      expect(arscName, 'com.example.aabtest');
      final arscText = utf8.decode(arsc, allowMalformed: true);
      expect(arscText, contains('AAB Test'));
      expect(arscText, contains('Prueba AAB'));
      expect(arscText, contains('res/xml/splits0.xml'));
      expect(arscText, contains('res/xml/locales_config.xml'));
      expect(arscText, contains('Bold move'));

      final splitsText = utf8.decode(
        baseEntries['res/xml/splits0.xml']!.bytes,
        allowMalformed: true,
      );
      expect(splitsText, contains('es'));
      expect(splitsText, contains('fr'));
      expect(splitsText, contains('feature'));
      final localesText = utf8.decode(
        baseEntries['res/xml/locales_config.xml']!.bytes,
        allowMalformed: true,
      );
      expect(localesText, contains('es'));

      final featureEntries = _readZip(
        File('$outDir/feature.apk').readAsBytesSync(),
      );
      final featureManifest = parseAndroidManifest(
        featureEntries['AndroidManifest.xml']!.bytes,
      );
      expect(featureManifest.packageName, 'com.example.aabtest');
      expect(featureManifest.versionCode, 42);
      expect(
        featureEntries.keys,
        containsAll([
          'resources.arsc',
          'classes.dex',
          'assets/feature.txt',
          'lib/arm64-v8a/libfeat.so',
        ]),
      );
      expect(featureEntries.containsKey('lib/armeabi-v7a/libfeat.so'), isFalse);
      expect(
        featureEntries['classes.dex']!.bytes,
        utf8.encode('feature-dex' * 20),
      );
      final featureArsc = utf8.decode(
        featureEntries['resources.arsc']!.bytes,
        allowMalformed: true,
      );
      expect(featureArsc, contains('Titre fonctionnalite'));
      final featureManifestText = _utf16leText(
        featureEntries['AndroidManifest.xml']!.bytes,
      );
      expect(featureManifestText, contains('isFeatureSplit'));
      expect(featureManifestText, contains('feature'));

      final packEntries = _readZip(File('$outDir/pack.apk').readAsBytesSync());
      expect(
        packEntries.keys,
        containsAll(['AndroidManifest.xml', 'assets/pack.txt']),
      );
      expect(packEntries.containsKey('resources.arsc'), isFalse);
      expect(packEntries['assets/pack.txt']!.method, 0);
      final packManifest = parseAndroidManifest(
        packEntries['AndroidManifest.xml']!.bytes,
      );
      expect(packManifest.packageName, 'com.example.aabtest');
      expect(baseEntries.containsKey('AndroidManifest.xml'), isTrue);
    });

    test(
      'uses stored compression for dex and libraries when the device needs it',
      () {
        final entries = _fixtureEntries(
          bundleConfig: _bundleConfigPb(
            storeNative: false,
            nativeAlignment: 1,
            storeDex: false,
            storedGlobs: const [],
          ),
          includeFeature: false,
        );
        final aabFile = File('${tempDir.path}/compressed.aab')
          ..writeAsBytesSync(_aab(entries));
        final outDir = '${tempDir.path}/compressed-out';
        final result = convertAabToApks(
          inputPath: aabFile.path,
          outputDir: outDir,
          device: const AabDeviceProfile(sdk: 34, abis: ['arm64-v8a']),
          identity: identity,
        );
        expect(result.outputs.map((o) => o.moduleName), ['base']);
        final apkEntries = _readZip(
          File(result.outputs.first.path).readAsBytesSync(),
        );
        expect(apkEntries['classes.dex']!.method, 8);
        expect(apkEntries['lib/arm64-v8a/libfoo.so']!.method, 8);
      },
    );
  });

  group('errors', () {
    AabErrorCode errorFor(
      String name,
      Uint8List bytes, {
      AabDeviceProfile device = const AabDeviceProfile(
        sdk: 34,
        abis: ['arm64-v8a'],
      ),
      String? fileName,
    }) {
      final file = File('${tempDir.path}/${fileName ?? name}')
        ..writeAsBytesSync(bytes);
      try {
        convertAabToApks(
          inputPath: file.path,
          outputDir: '${tempDir.path}/$name-out',
          device: device,
          identity: identity,
        );
        fail('$name should fail');
      } on AabException catch (error) {
        return error.code;
      }
    }

    test('rejects a missing file', () {
      expect(
        () => inspectAabBundle('${tempDir.path}/missing.aab'),
        throwsA(
          isA<AabException>().having(
            (e) => e.code,
            'code',
            AabErrorCode.inputNotFound,
          ),
        ),
      );
    });

    test('rejects a non-archive file', () {
      expect(
        errorFor('notzip', _bytes('hello world')),
        AabErrorCode.invalidArchive,
      );
    });

    test('rejects an archive without a bundle config', () {
      final entries = _without(_fixtureEntries(), 'BundleConfig.pb');
      expect(errorFor('noconfig', _aab(entries)), AabErrorCode.notAppBundle);
    });

    test('rejects a bundle that is not an app', () {
      final entries = _fixtureEntries(bundleConfig: _bundleConfigPb(type: 2));
      expect(errorFor('notapp', _aab(entries)), AabErrorCode.notAnApp);
    });

    test('rejects an app that needs a newer Android version', () {
      final entries = _fixtureEntries(minSdk: 35);
      expect(errorFor('newsdk', _aab(entries)), AabErrorCode.sdkTooNew);
    });

    test('rejects an app that needs runtime SDKs', () {
      final entries = _fixtureEntries(includeRuntimeSdk: true);
      expect(
        errorFor('runtimesdk', _aab(entries)),
        AabErrorCode.needsRuntimeSdk,
      );
    });

    test('rejects an app without code for the device processor', () {
      final entries = _fixtureEntries(baseAbi: 'x86', includeFeature: false);
      expect(errorFor('noabi', _aab(entries)), AabErrorCode.noAbiForDevice);
    });

    test('rejects damaged protobuf data', () {
      final entries = _replace(_fixtureEntries(), 'BundleConfig.pb', [
        0xff,
        0xff,
        0xff,
      ]);
      expect(errorFor('badproto', _aab(entries)), AabErrorCode.damagedProtobuf);
    });

    test('rejects an unsupported resource qualifier', () {
      final table = _tableBytes([
        _PkgDef(0x7f, 'com.example.aabtest', [
          _TypeDef(1, 'string', [
            _EntryDef(0, 'app_name', [
              _Cv([..._vField(50, 1)], _itemString('AAB Test')),
            ]),
          ]),
        ]),
      ]);
      final entries = _replace(_fixtureEntries(), 'base/resources.pb', table);
      expect(
        errorFor('badconfig', _aab(entries)),
        AabErrorCode.unsupportedQualifier,
      );
    });

    test('rejects an APK file name', () {
      expect(
        errorFor('some.apk', _aab(_fixtureEntries())),
        AabErrorCode.unsupportedInput,
      );
    });
  });

  group('install service', () {
    test('inspects an app bundle through an isolate', () async {
      final aabFile = File('${tempDir.path}/service.aab')
        ..writeAsBytesSync(_aab(_fixtureEntries()));
      final info = await const AabInstallService().inspect(aabFile.path);
      expect(info.packageName, 'com.example.aabtest');
      expect(info.versionName, '1.2.3');
      expect(info.modules.map((m) => m.name), contains('feature'));
    });

    test('reports bundle errors through an isolate', () async {
      await expectLater(
        const AabInstallService().inspect(
          '${tempDir.path}/missing-service.aab',
        ),
        throwsA(
          isA<AabException>().having(
            (e) => e.code,
            'code',
            AabErrorCode.inputNotFound,
          ),
        ),
      );
    });

    test('converts and reuses the signing key through isolates', () async {
      final aabFile = File('${tempDir.path}/service_convert.aab')
        ..writeAsBytesSync(_aab(_fixtureEntries()));
      final identityFile = '${tempDir.path}/service_signer.json';
      const service = AabInstallService(keyBits: 1024);
      const device = AabDeviceProfile(
        sdk: 34,
        abis: ['arm64-v8a'],
        hasFeature: _alwaysFeature,
      );
      final first = await service.convert(
        inputPath: aabFile.path,
        outputDir: '${tempDir.path}/service-out-1',
        identityPath: identityFile,
        device: device,
        features: const ['android.hardware.camera'],
      );
      expect(first.identityRegenerated, isTrue);
      expect(first.result.packageName, 'com.example.aabtest');
      expect(first.result.outputs.first.isBase, isTrue);
      expect(first.result.outputs.first.path, endsWith('/base.apk'));
      expect(File(first.result.outputs.first.path).existsSync(), isTrue);
      expect(File(identityFile).existsSync(), isTrue);
      final second = await service.convert(
        inputPath: aabFile.path,
        outputDir: '${tempDir.path}/service-out-2',
        identityPath: identityFile,
        device: device,
      );
      expect(second.identityRegenerated, isFalse);
      expect(second.result.packageName, 'com.example.aabtest');
      expect(File(second.result.outputs.first.path).existsSync(), isTrue);
    });
  });
}

bool _alwaysFeature(String name, int version) => true;
