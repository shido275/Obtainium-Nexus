import 'dart:convert';
import 'dart:typed_data';

import 'package:xml/xml.dart';

class PlistFormatException implements Exception {
  final String message;

  const PlistFormatException(this.message);

  @override
  String toString() => 'PlistFormatException: $message';
}

class PlistParser {
  static const List<int> _binaryMagic = [
    0x62,
    0x70,
    0x6c,
    0x69,
    0x73,
    0x74,
    0x30,
    0x30,
  ];

  static dynamic parse(List<int> input) {
    final bytes = input is Uint8List ? input : Uint8List.fromList(input);
    if (bytes.length >= _binaryMagic.length &&
        _matchesMagic(bytes, _binaryMagic)) {
      return _BinaryPlistParser(bytes).parse();
    }
    final text = _decodeUtf8(bytes);
    return _parseXmlPlist(text);
  }

  static bool _matchesMagic(Uint8List bytes, List<int> magic) {
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) return false;
    }
    return true;
  }

  static String _decodeUtf8(Uint8List bytes) {
    try {
      var text = utf8.decode(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      return text;
    } on FormatException {
      throw const PlistFormatException(
        'Plist is not valid UTF-8 XML or a binary plist',
      );
    }
  }

  static dynamic _parseXmlPlist(String text) {
    final trimmed = text.trimLeft();
    if (!trimmed.startsWith('<')) {
      throw const PlistFormatException('Unsupported plist format');
    }
    final XmlDocument document;
    try {
      document = XmlDocument.parse(text);
    } catch (e) {
      throw PlistFormatException('Malformed XML plist: $e');
    }
    final root = document.rootElement;
    if (root.name.local != 'plist') {
      throw PlistFormatException(
        'Expected a plist root element, found <${root.name.local}>',
      );
    }
    final values = root.childElements.toList();
    if (values.isEmpty) {
      throw const PlistFormatException('Plist has no value');
    }
    if (values.length > 1) {
      throw const PlistFormatException('Plist has more than one root value');
    }
    return _parseXmlElement(values.first);
  }

  static dynamic _parseXmlElement(XmlElement element) {
    switch (element.name.local) {
      case 'dict':
        final map = <String, dynamic>{};
        final children = element.childElements.toList();
        for (var i = 0; i < children.length; i += 2) {
          final keyElement = children[i];
          if (keyElement.name.local != 'key') {
            throw PlistFormatException(
              'Expected <key> in plist dict, found <${keyElement.name.local}>',
            );
          }
          if (i + 1 >= children.length) {
            throw PlistFormatException(
              'Missing value for plist key "${keyElement.innerText}"',
            );
          }
          map[keyElement.innerText] = _parseXmlElement(children[i + 1]);
        }
        return map;
      case 'array':
        return element.childElements.map(_parseXmlElement).toList();
      case 'string':
        return element.innerText;
      case 'integer':
        final raw = element.innerText.trim();
        final value = int.tryParse(raw);
        if (value == null) {
          throw PlistFormatException('Invalid integer in plist: "$raw"');
        }
        return value;
      case 'real':
        final raw = element.innerText.trim();
        final value = double.tryParse(raw);
        if (value == null) {
          throw PlistFormatException('Invalid real in plist: "$raw"');
        }
        return value;
      case 'true':
        return true;
      case 'false':
        return false;
      case 'date':
        final raw = element.innerText.trim();
        final parsed = DateTime.tryParse(raw);
        if (parsed == null) {
          throw PlistFormatException('Invalid date in plist: "$raw"');
        }
        return parsed;
      case 'data':
        final raw = element.innerText.replaceAll(RegExp(r'\s+'), '');
        try {
          return base64.decode(raw);
        } on FormatException {
          throw const PlistFormatException('Invalid base64 data in plist');
        }
      default:
        throw PlistFormatException(
          'Unsupported plist element <${element.name.local}>',
        );
    }
  }
}

class _BinaryPlistParser {
  _BinaryPlistParser(this.bytes);

  final Uint8List bytes;
  final Map<int, dynamic> _cache = {};
  final Set<int> _visiting = {};
  static const double _appleEpochOffset = 978307200;

  late final int _offsetSize;
  late final int _refSize;
  late final int _objectCount;
  late final int _topObject;
  late final int _offsetTableOffset;

  dynamic parse() {
    if (bytes.length < 8 + 32) {
      throw const PlistFormatException('Binary plist is truncated');
    }
    final trailer = bytes.length - 32;
    _offsetSize = bytes[trailer + 6];
    _refSize = bytes[trailer + 7];
    if (_offsetSize < 1 || _offsetSize > 8 || _refSize < 1 || _refSize > 8) {
      throw const PlistFormatException(
        'Binary plist has invalid trailer sizes',
      );
    }
    _objectCount = _readUnsigned(trailer + 8, 8);
    _topObject = _readUnsigned(trailer + 16, 8);
    _offsetTableOffset = _readUnsigned(trailer + 24, 8);
    if (_objectCount == 0 || _topObject >= _objectCount) {
      throw const PlistFormatException(
        'Binary plist has an invalid object table',
      );
    }
    if (_objectCount > trailer ||
        _offsetTableOffset >= trailer ||
        _offsetTableOffset + _objectCount * _offsetSize > trailer) {
      throw const PlistFormatException(
        'Binary plist offset table is out of bounds',
      );
    }
    return _readObject(_topObject, 0);
  }

  int _readUnsigned(int offset, int size) {
    _ensure(offset, size);
    var value = 0;
    for (var i = 0; i < size; i++) {
      value = (value << 8) | bytes[offset + i];
      if (value < 0) {
        throw const PlistFormatException('Binary plist value is too large');
      }
    }
    return value;
  }

  BigInt _readBigInt(int offset, int size, {required bool signed}) {
    _ensure(offset, size);
    var value = BigInt.zero;
    for (var i = 0; i < size; i++) {
      value = (value << 8) | BigInt.from(bytes[offset + i]);
    }
    if (signed && size > 0 && (bytes[offset] & 0x80) != 0) {
      value -= BigInt.one << (size * 8);
    }
    return value;
  }

  void _ensure(int offset, int length) {
    if (offset < 0 ||
        length < 0 ||
        offset > bytes.length ||
        length > bytes.length - offset) {
      throw const PlistFormatException('Binary plist is truncated');
    }
  }

  int _objectOffset(int index) {
    if (index < 0 || index >= _objectCount) {
      throw const PlistFormatException(
        'Binary plist object reference is out of range',
      );
    }
    final tablePosition = _offsetTableOffset + index * _offsetSize;
    final offset = _readUnsigned(tablePosition, _offsetSize);
    if (offset < 8 || offset >= _offsetTableOffset) {
      throw const PlistFormatException(
        'Binary plist object offset is out of bounds',
      );
    }
    return offset;
  }

  dynamic _readObject(int index, int depth) {
    if (depth > 256) {
      throw const PlistFormatException('Binary plist is nested too deeply');
    }
    if (_cache.containsKey(index)) return _cache[index];
    if (!_visiting.add(index)) {
      throw const PlistFormatException(
        'Binary plist contains a reference cycle',
      );
    }
    try {
      final value = _decodeObject(index, depth);
      _cache[index] = value;
      return value;
    } finally {
      _visiting.remove(index);
    }
  }

  dynamic _decodeObject(int index, int depth) {
    final offset = _objectOffset(index);
    final marker = bytes[offset];
    final type = marker >> 4;
    final info = marker & 0x0f;
    switch (type) {
      case 0x0:
        if (info == 0x0 || info == 0xf) return null;
        if (info == 0x8) return false;
        if (info == 0x9) return true;
        throw PlistFormatException(
          'Unsupported binary plist marker 0x${marker.toRadixString(16)}',
        );
      case 0x1:
        return _decodeInteger(offset, info);
      case 0x2:
        return _decodeReal(offset, info);
      case 0x3:
        if (info != 0x3) {
          throw const PlistFormatException('Invalid binary plist date marker');
        }
        _ensure(offset + 1, 8);
        final seconds = ByteData.sublistView(
          bytes,
        ).getFloat64(offset + 1, Endian.big);
        final millis = ((_appleEpochOffset + seconds) * 1000).round();
        return DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
      case 0x4:
        final length = _readLength(info, offset);
        _ensure(length.payloadOffset, length.value);
        return Uint8List.fromList(
          bytes.sublist(
            length.payloadOffset,
            length.payloadOffset + length.value,
          ),
        );
      case 0x5:
        final length = _readLength(info, offset);
        _ensure(length.payloadOffset, length.value);
        return latin1.decode(
          Uint8List.sublistView(
            bytes,
            length.payloadOffset,
            length.payloadOffset + length.value,
          ),
          allowInvalid: true,
        );
      case 0x6:
        final length = _readLength(info, offset);
        _ensure(length.payloadOffset, length.value * 2);
        final units = List<int>.generate(length.value, (i) {
          final position = length.payloadOffset + i * 2;
          return (bytes[position] << 8) | bytes[position + 1];
        });
        return String.fromCharCodes(units);
      case 0x8:
        final size = info + 1;
        _ensure(offset + 1, size);
        return _readUnsigned(offset + 1, size);
      case 0xa:
      case 0xc:
        final length = _readLength(info, offset);
        final refs = _readRefs(length.payloadOffset, length.value);
        return refs.map((ref) => _readObject(ref, depth + 1)).toList();
      case 0xd:
        final length = _readLength(info, offset);
        final keyRefs = _readRefs(length.payloadOffset, length.value);
        final valueRefs = _readRefs(
          length.payloadOffset + length.value * _refSize,
          length.value,
        );
        final map = <String, dynamic>{};
        for (var i = 0; i < length.value; i++) {
          final key = _readObject(keyRefs[i], depth + 1);
          if (key is! String) {
            throw const PlistFormatException(
              'Binary plist dictionary key is not a string',
            );
          }
          map[key] = _readObject(valueRefs[i], depth + 1);
        }
        return map;
      default:
        throw PlistFormatException(
          'Unsupported binary plist marker 0x${marker.toRadixString(16)}',
        );
    }
  }

  dynamic _decodeInteger(int offset, int info) {
    if (info > 4) {
      throw const PlistFormatException('Unsupported binary plist integer size');
    }
    final size = 1 << info;
    _ensure(offset + 1, size);
    final value = _readBigInt(offset + 1, size, signed: true);
    if (!value.isValidInt) {
      throw const PlistFormatException('Binary plist integer is too large');
    }
    return value.toInt();
  }

  double _decodeReal(int offset, int info) {
    if (info == 2) {
      _ensure(offset + 1, 4);
      return ByteData.sublistView(bytes).getFloat32(offset + 1, Endian.big);
    }
    if (info == 3) {
      _ensure(offset + 1, 8);
      return ByteData.sublistView(bytes).getFloat64(offset + 1, Endian.big);
    }
    throw const PlistFormatException('Invalid binary plist real marker');
  }

  ({int value, int payloadOffset}) _readLength(int info, int offset) {
    if (info < 0x0f) {
      return (value: info, payloadOffset: offset + 1);
    }
    final intOffset = offset + 1;
    _ensure(intOffset, 1);
    final intMarker = bytes[intOffset];
    if ((intMarker >> 4) != 0x1) {
      throw const PlistFormatException('Invalid binary plist length marker');
    }
    final intInfo = intMarker & 0x0f;
    if (intInfo > 3) {
      throw const PlistFormatException('Unsupported binary plist length size');
    }
    final size = 1 << intInfo;
    _ensure(intOffset + 1, size);
    final value = _readUnsigned(intOffset + 1, size);
    return (value: value, payloadOffset: intOffset + 1 + size);
  }

  List<int> _readRefs(int position, int count) {
    if (count < 0 || count > bytes.length) {
      throw const PlistFormatException('Binary plist collection is too large');
    }
    _ensure(position, count * _refSize);
    return List<int>.generate(
      count,
      (i) => _readUnsigned(position + i * _refSize, _refSize),
    );
  }
}
