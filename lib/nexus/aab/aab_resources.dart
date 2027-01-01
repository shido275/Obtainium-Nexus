import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/aab/aab_proto.dart';

// Resource-table conversion follows the GPL-3.0 XFiles AAB installer
// implementation by the Local1st XFiles contributors, ported to Dart.

class ValueType {
  static const int nullValue = 0x00;
  static const int reference = 0x01;
  static const int attribute = 0x02;
  static const int string = 0x03;
  static const int float = 0x04;
  static const int dimension = 0x05;
  static const int fraction = 0x06;
  static const int dynamicReference = 0x07;
  static const int dynamicAttribute = 0x08;
  static const int dec = 0x10;
  static const int hex = 0x11;
  static const int boolean = 0x12;
  static const int colorArgb8 = 0x1c;
  static const int colorRgb8 = 0x1d;
  static const int colorArgb4 = 0x1e;
  static const int colorRgb4 = 0x1f;
}

class ItemReader {
  static const int _referenceField = 1;
  static const int stringField = 2;
  static const int rawStringField = 3;
  static const int styledStringField = 4;
  static const int fileField = 5;
  static const int _idField = 6;
  static const int _primitiveField = 7;
  static const int _protoXml = 3;

  int type = 0;
  int data = 0;
  ProtoMessage? text;
  int textKind = 0;
  bool isProtoXml = false;

  void read(ProtoMessage? item) {
    _set(ValueType.nullValue, 0);
    text = null;
    isProtoXml = false;
    item?.forEachField((kind) {
      switch (kind) {
        case _referenceField:
          _reference(item.messageValue);
        case stringField || rawStringField || styledStringField || fileField:
          _set(ValueType.string, 0);
          textKind = kind;
          text = item.messageValue;
          if (kind == fileField) {
            isProtoXml = item.messageValue.integer(2) == _protoXml;
          }
        case _idField:
          _set(ValueType.boolean, 0);
        case _primitiveField:
          _primitive(item.messageValue);
      }
    });
  }

  void _reference(ProtoMessage message) {
    var id = 0;
    var isAttribute = false;
    var isDynamic = false;
    message.forEachField((field) {
      switch (field) {
        case 1:
          isAttribute = message.intValue == 1;
        case 2:
          id = message.intValue;
        case 5:
          isDynamic = message.messageValue.integer(1) != 0;
      }
    });
    final int resultType;
    if (isAttribute && isDynamic && id != 0) {
      resultType = ValueType.dynamicAttribute;
    } else if (isAttribute) {
      resultType = ValueType.attribute;
    } else if (isDynamic && id != 0) {
      resultType = ValueType.dynamicReference;
    } else {
      resultType = ValueType.reference;
    }
    _set(resultType, id);
  }

  void _primitive(ProtoMessage message) {
    message.forEachField((field) {
      switch (field) {
        case 1:
          _set(ValueType.nullValue, 0);
        case 2:
          _set(ValueType.nullValue, 1);
        case 3:
          _set(ValueType.float, message.intValue);
        case 6:
          _set(ValueType.dec, message.intValue);
        case 7:
          _set(ValueType.hex, message.intValue);
        case 8:
          _set(ValueType.boolean, message.intValue != 0 ? -1 : 0);
        case 9:
          _set(ValueType.colorArgb8, message.intValue);
        case 10:
          _set(ValueType.colorRgb8, message.intValue);
        case 11:
          _set(ValueType.colorArgb4, message.intValue);
        case 12:
          _set(ValueType.colorRgb4, message.intValue);
        case 4 || 13:
          _set(ValueType.dimension, message.intValue);
        case 5 || 14:
          _set(ValueType.fraction, message.intValue);
      }
    });
  }

  void _set(int type, int data) {
    this.type = type;
    this.data = data;
  }
}

class ResourceConfig {
  static const int size = 64;
  static const int _mcc = 1;
  static const int _mnc = 2;
  static const int _locale = 3;
  static const int _layoutDirection = 4;
  static const int _screenWidth = 5;
  static const int _screenHeight = 6;
  static const int _widthDp = 7;
  static const int _heightDp = 8;
  static const int _smallestWidthDp = 9;
  static const int _screenSize = 10;
  static const int _screenLong = 11;
  static const int _screenRound = 12;
  static const int _wideColorGamut = 13;
  static const int _hdr = 14;
  static const int _orientation = 15;
  static const int _uiModeType = 16;
  static const int _uiModeNight = 17;
  static const int _density = 18;
  static const int _touchscreen = 19;
  static const int _keysHidden = 20;
  static const int _keyboard = 21;
  static const int _navHidden = 22;
  static const int _navigation = 23;
  static const int _sdkVersion = 24;
  static const int _product = 25;
  static const int _grammaticalGender = 26;
  static const int _fieldCount = 27;

  static final List<int> _kinds = List<int>.filled(_fieldCount, 0)
    ..[_mcc] = 0x1
    ..[_mnc] = 0x2
    ..[_touchscreen] = 0x8
    ..[_keyboard] = 0x10
    ..[_keysHidden] = 0x20
    ..[_navHidden] = 0x20
    ..[_navigation] = 0x40
    ..[_orientation] = 0x80
    ..[_density] = 0x100
    ..[_screenWidth] = 0x200
    ..[_screenHeight] = 0x200
    ..[_widthDp] = 0x200
    ..[_heightDp] = 0x200
    ..[_sdkVersion] = 0x400
    ..[_screenSize] = 0x800
    ..[_screenLong] = 0x800
    ..[_uiModeType] = 0x1000
    ..[_uiModeNight] = 0x1000
    ..[_smallestWidthDp] = 0x2000
    ..[_layoutDirection] = 0x4000
    ..[_screenRound] = 0x8000
    ..[_wideColorGamut] = 0x10000
    ..[_hdr] = 0x10000
    ..[_grammaticalGender] = 0x20000;

  final List<int> _fields;
  final String locale;
  late final Uint8List binary;

  ResourceConfig._(this._fields, this.locale) {
    binary = _encode();
  }

  int diff(ResourceConfig other) {
    var result = locale != other.locale ? 0x4 : 0;
    for (var field = 1; field < _fieldCount; field++) {
      if (_fields[field] != other._fields[field]) {
        result |= _kinds[field];
      }
    }
    return result;
  }

  Uint8List _encode() {
    final out = LittleEndian(size);
    out.u32(size);
    out.u16(_fields[_mcc]);
    out.u16(_fields[_mnc]);
    final tags = _LocaleTag(locale);
    out.appendBytes(tags.language);
    out.appendBytes(tags.region);
    out.u8(_fields[_orientation]);
    out.u8(_fields[_touchscreen]);
    out.u16(_fields[_density]);
    out.u8(_fields[_keyboard]);
    out.u8(_fields[_navigation]);
    out.u8(_fields[_keysHidden] | (_fields[_navHidden] << 2));
    out.u8(_fields[_grammaticalGender]);
    out.u16(_fields[_screenWidth]);
    out.u16(_fields[_screenHeight]);
    out.u16(_fields[_sdkVersion]);
    out.u16(0);
    out.u8(
      _fields[_screenSize] |
          (_yesNo(_fields[_screenLong]) << 4) |
          (_fields[_layoutDirection] << 6),
    );
    out.u8(_fields[_uiModeType] | (_yesNo(_fields[_uiModeNight]) << 4));
    out.u16(_fields[_smallestWidthDp]);
    out.u16(_fields[_widthDp]);
    out.u16(_fields[_heightDp]);
    out.appendBytes(tags.script);
    out.appendBytes(tags.variant);
    out.u8(_yesNo(_fields[_screenRound]));
    out.u8(_yesNo(_fields[_wideColorGamut]) | (_yesNo(_fields[_hdr]) << 2));
    out.zeros(size - out.size);
    return out.toBytes();
  }

  static int _yesNo(int value) => value == 0 ? 0 : 3 - value;

  static ResourceConfig of(ProtoMessage? message) {
    final fields = List<int>.filled(_fieldCount, 0);
    var locale = '';
    if (message != null) {
      final msg = message;
      msg.forEachField((field) {
        if (field == _locale) {
          locale = msg.stringValue;
        } else if (field == _product) {
          // The product variant was settled when the app was linked.
        } else if (field >= 1 && field < _fieldCount) {
          fields[field] = msg.intValue;
        } else {
          throw const AabException(
            AabErrorCode.unsupportedQualifier,
            'The app uses a resource qualifier that is too new',
          );
        }
      });
    }
    return ResourceConfig._(fields, locale);
  }
}

class _LocaleTag {
  final Uint8List language = Uint8List(2);
  final Uint8List region = Uint8List(2);
  final Uint8List script = Uint8List(4);
  final Uint8List variant = Uint8List(8);

  _LocaleTag(String tag) {
    final parts = tag.split('-');
    _pack(parts[0].toLowerCase(), 'a', language);
    for (final part in parts.skip(1)) {
      if (part.length == 4 && !_isDigit(part.codeUnitAt(0))) {
        final normalized =
            part.toLowerCase().substring(0, 1).toUpperCase() +
            part.toLowerCase().substring(1);
        _ascii(normalized, script);
      } else if (part.length >= 2 && part.length <= 3) {
        _pack(part.toUpperCase(), '0', region);
      } else if (part.length >= 4 && part.length <= 8) {
        _ascii(part.toLowerCase(), variant);
      } else {
        break;
      }
    }
  }

  static bool _isDigit(int code) => code >= 0x30 && code <= 0x39;

  static void _ascii(String text, Uint8List to) {
    final units = text.codeUnits;
    for (var i = 0; i < units.length && i < to.length; i++) {
      to[i] = units[i] & 0xff;
    }
  }

  static void _pack(String code, String base, Uint8List to) {
    if (code.length == 2) {
      _ascii(code, to);
    } else if (code.length == 3) {
      final baseCode = base.codeUnitAt(0);
      final first = (code.codeUnitAt(0) - baseCode) & 0x7f;
      final second = (code.codeUnitAt(1) - baseCode) & 0x7f;
      final third = (code.codeUnitAt(2) - baseCode) & 0x7f;
      to[0] = (0x80 | (third << 2) | (second >> 3)) & 0xff;
      to[1] = ((second << 5) | first) & 0xff;
    }
  }
}

class StringPool {
  static const int _resStringPoolType = 0x0001;
  static const int _header = 28;
  static const int _flagUtf8 = 0x100;
  static const int _end = -1;
  static const int _maxUtf8 = 0x7fff;

  final bool _utf16;
  final LittleEndian _encoded = LittleEndian(1024);
  final List<int> _offsets = [];
  final Map<int, Uint8List> _long = {};
  List<int> _table = List<int>.filled(64, 0);
  final List<int> _hashes = [];
  final List<Uint8List> _styled = [];
  final List<List<int>> _spans = [];
  final Map<String, int> _styledIndices = {};

  StringPool([this._utf16 = false]);

  int get styledCount => _styled.length;
  int get count => _styled.length + _offsets.length;

  int add(String string) {
    final bytes = utf8.encode(string);
    return addBytes(bytes, 0, bytes.length);
  }

  int addBytes(List<int> bytes, int from, int to) {
    var hash = 0;
    for (var i = from; i < to; i++) {
      if ((bytes[i] & 0xf8) == 0xf0) {
        final modified = _modified(bytes, from, to);
        return addBytes(modified, 0, modified.length);
      }
      hash = hash * 31 + bytes[i];
    }
    hash = hash ^ (hash >> 16);
    var slot = hash & (_table.length - 1);
    while (_table[slot] != 0) {
      final index = _table[slot] - 1;
      if (_hashes[index] == hash && _matches(index, bytes, from, to)) {
        return index;
      }
      slot = (slot + 1) & (_table.length - 1);
    }
    final index = _append(bytes, from, to, hash);
    _table[slot] = index + 1;
    if (_offsets.length * 2 > _table.length) _grow();
    return index;
  }

  int addDistinct(String string) {
    final bytes = _modified(utf8.encode(string), 0, utf8.encode(string).length);
    return _append(bytes, 0, bytes.length, 0);
  }

  int addStyled(String key, List<int> string, List<int> Function() spans) {
    final existing = _styledIndices[key];
    if (existing != null) return existing;
    _styled.add(_modified(string, 0, string.length));
    _spans.add(spans());
    final index = _styled.length - 1;
    _styledIndices[key] = index;
    return index;
  }

  int _append(List<int> bytes, int from, int to, int hash) {
    final index = _offsets.length;
    _offsets.add(_encoded.size);
    _hashes.add(hash);
    final units = _utf16Length(bytes, from, to);
    if (to - from > _maxUtf8) {
      _long[index] = Uint8List.fromList(bytes.sublist(from, to));
    } else {
      _encodeUtf8(_encoded, bytes, from, to, units);
    }
    return index;
  }

  bool _matches(int index, List<int> bytes, int from, int to) {
    final other = _long[index];
    if (other != null) {
      if (other.length != to - from) return false;
      for (var i = 0; i < other.length; i++) {
        if (other[i] != bytes[from + i]) return false;
      }
      return true;
    }
    var matched = true;
    _locate(index, (start, end) {
      if (end - start != to - from) {
        matched = false;
        return;
      }
      for (var i = 0; i < end - start; i++) {
        if (_encoded.buffer[start + i] != bytes[from + i]) {
          matched = false;
          return;
        }
      }
    });
    return matched;
  }

  void _locate(int index, void Function(int from, int to) action) {
    final pool = _encoded.buffer;
    var at = _offsets[index];
    at += (pool[at] & 0x80) != 0 ? 2 : 1;
    var length = pool[at++];
    if ((length & 0x80) != 0) {
      length = ((length & 0x7f) << 8) | (pool[at++] & 0xff);
    }
    action(at, at + length);
  }

  void _grow() {
    final old = _table;
    _table = List<int>.filled(old.length * 2, 0);
    for (final entry in old) {
      if (entry == 0) continue;
      var slot = _hashes[entry - 1] & (_table.length - 1);
      while (_table[slot] != 0) {
        slot = (slot + 1) & (_table.length - 1);
      }
      _table[slot] = entry;
    }
  }

  void writeTo(Parts parts) {
    final wide =
        _utf16 || _long.isNotEmpty || _styled.any((s) => s.length > _maxUtf8);
    final styledStrings = LittleEndian();
    final index = LittleEndian(_header + (count + _styled.length) * 4);
    index.zeros(_header);
    for (final string in _styled) {
      index.u32(styledStrings.size);
      if (wide) {
        _encodeUtf16(styledStrings, string, 0, string.length);
      } else {
        _encodeUtf8(
          styledStrings,
          string,
          0,
          string.length,
          _utf16Length(string, 0, string.length),
        );
      }
    }
    final LittleEndian strings;
    if (wide) {
      strings = LittleEndian(_encoded.size * 2);
      for (var i = 0; i < _offsets.length; i++) {
        index.u32(styledStrings.size + strings.size);
        final long = _long[i];
        if (long != null) {
          _encodeUtf16(strings, long, 0, long.length);
        } else {
          _locate(i, (from, to) {
            _encodeUtf16(strings, _encoded.buffer, from, to);
          });
        }
      }
    } else {
      strings = _encoded;
      for (var i = 0; i < _offsets.length; i++) {
        index.u32(styledStrings.size + _offsets[i]);
      }
    }
    final styles = LittleEndian();
    for (final span in _spans) {
      index.u32(styles.size);
      for (var i = 0; i < span.length; i++) {
        styles.u32(i % 3 == 0 ? span[i] + _styled.length : span[i]);
      }
      styles.u32(_end);
    }
    if (_styled.isNotEmpty) {
      styles.u32(_end);
      styles.u32(_end);
    }
    final padding = (-(styledStrings.size + strings.size)) & 3;
    final stringsStart = index.size;
    final stylesStart =
        stringsStart + styledStrings.size + strings.size + padding;
    index.set32(0, _resStringPoolType | (_header << 16));
    index.set32(4, stylesStart + styles.size);
    index.set32(8, count);
    index.set32(12, _styled.length);
    index.set32(16, wide ? 0 : _flagUtf8);
    index.set32(20, stringsStart);
    index.set32(24, _styled.isEmpty ? 0 : stylesStart);
    parts.add(index);
    parts.add(styledStrings);
    parts.add(strings);
    parts.add(LittleEndian(4)..zeros(padding));
    parts.add(styles);
  }

  static Uint8List _modified(List<int> bytes, int from, int to) {
    var hasLong = false;
    for (var i = from; i < to; i++) {
      if ((bytes[i] & 0xf8) == 0xf0) {
        hasLong = true;
        break;
      }
    }
    if (!hasLong) {
      return bytes is Uint8List && from == 0 && to == bytes.length
          ? bytes
          : Uint8List.fromList(bytes.sublist(from, to));
    }
    final out = LittleEndian(to - from + 16);
    final text = utf8.decode(bytes.sublist(from, to), allowMalformed: true);
    for (final code in text.codeUnits) {
      if (code >= 1 && code <= 0x7f) {
        out.u8(code);
      } else if (code <= 0x7ff) {
        out.u8(0xc0 | (code >> 6));
        out.u8(0x80 | (code & 0x3f));
      } else {
        out.u8(0xe0 | (code >> 12));
        out.u8(0x80 | ((code >> 6) & 0x3f));
        out.u8(0x80 | (code & 0x3f));
      }
    }
    return out.toBytes();
  }

  static int _utf16Length(List<int> bytes, int from, int to) {
    var units = 0;
    for (var i = from; i < to; i++) {
      if ((bytes[i] & 0xc0) != 0x80) units++;
    }
    return units;
  }

  static void _encodeUtf8(
    LittleEndian out,
    List<int> bytes,
    int from,
    int to,
    int units,
  ) {
    _length8(out, units);
    _length8(out, to - from);
    out.appendBytes(bytes, from, to - from);
    out.u8(0);
  }

  static void _length8(LittleEndian out, int length) {
    if (length > 0x7f) out.u8((length >> 8) | 0x80);
    out.u8(length);
  }

  static void _encodeUtf16(
    LittleEndian out,
    List<int> bytes,
    int from,
    int to,
  ) {
    final length = _utf16Length(bytes, from, to);
    if (length > 0x7fff) out.u16((length >> 16) | 0x8000);
    out.u16(length);
    var at = from;
    while (at < to) {
      final first = bytes[at++] & 0xff;
      var code = first < 0x80
          ? first
          : first < 0xe0
          ? first & 0x1f
          : first & 0x0f;
      while (at < to && (bytes[at] & 0xc0) == 0x80) {
        code = (code << 6) | (bytes[at++] & 0x3f);
      }
      out.u16(code);
    }
    out.u16(0);
  }
}

class ResourceTable {
  static const String addedXmlPath = 'res/xml/';
  static const int _frameworkPackage = 0x01;
  static const int _appPackage = 0x7f;
  static const int _resTableType = 0x0002;
  static const int _resTablePackageType = 0x0200;
  static const int _resTableTypeType = 0x0201;
  static const int _resTableTypeSpecType = 0x0202;
  static const int _resTableLibraryType = 0x0203;
  static const int _packageHeader = 288;
  static const int _typeHeader = 20 + ResourceConfig.size;
  static const int _noEntry = -1;
  static const int _flagSparse = 1;
  static const int _sparsePercent = 60;
  static const int _entryComplex = 1;
  static const int _entryPublic = 2;
  static const int _entryWeak = 4;
  static const int _specPublic = 0x40000000;
  static const int _specStagedApi = 0x20000000;
  static const int _attributeType = 0x01000000;
  static const int _attributeMin = 0x01000001;
  static const int _attributeMax = 0x01000002;
  static const int _arrayKeys = 0x01000001;
  static const int _pluralKeys = 0x01000000;
  static const List<int> _plurals = [5, 6, 7, 8, 9, 4];

  final bool _sparse;
  final Parts file = Parts();
  final Set<String> protoXmlFiles = {};
  final LinkedHashSet<String> locales = LinkedHashSet<String>();
  final List<int> addedIds = [];
  bool isEmpty = true;
  final StringPool _strings = StringPool();
  final ItemReader _item = ItemReader();
  final Map<String, ResourceConfig> _configsByMessage = {};
  final Map<String, ResourceConfig> _configs = {};
  final List<_Entries> _allEntries = [];

  ResourceTable([this._sparse = false]);

  void convert(ProtoMessage proto, {List<String> addedXmlFiles = const []}) {
    final packages = <Parts>[];
    final libraries = <int, String>{};
    proto.forEachField((field) {
      if (field == 5) {
        final lib = proto.messageValue;
        libraries[lib.message(1)?.integer(1) ?? 0] = lib.string(2);
      }
    });
    var added = addedXmlFiles;
    proto.forEachField((field) {
      if (field == 2) {
        packages.add(_convertPackage(proto.messageValue, libraries, added));
        added = const [];
      }
    });
    isEmpty = packages.isEmpty;
    if (_strings.styledCount > 0) {
      for (final entries in _allEntries) {
        for (var i = 0; i < entries.strings.length; i++) {
          final at = entries.strings[i];
          entries.data.set32(at, entries.data.get32(at) + _strings.styledCount);
        }
      }
    }
    final pool = Parts();
    _strings.writeTo(pool);
    var packagesSize = 0;
    for (final pkg in packages) {
      packagesSize += pkg.size;
    }
    final header = LittleEndian(12);
    _chunk(header, _resTableType, 12, 12 + pool.size + packagesSize);
    header.u32(packages.length);
    file.add(header);
    file.addParts(pool);
    for (final pkg in packages) {
      file.addParts(pkg);
    }
  }

  Parts _convertPackage(
    ProtoMessage proto,
    Map<int, String> libraries,
    List<String> added,
  ) {
    final packageId = proto.message(1)?.integer(1) ?? 0;
    final name = proto.string(2);
    if (packageId != _frameworkPackage &&
        packageId != _appPackage &&
        !libraries.containsKey(packageId)) {
      libraries[packageId] = name;
    }
    final keys = StringPool();
    final typeNames = <String>[];
    final chunks = Parts();
    var hasXmlType = added.isEmpty;

    void addType(
      int id,
      String typeName,
      ProtoMessage? entries,
      List<String> addedHere,
    ) {
      if (id < 1 || id > 0xff) {
        throw const AabException(
          AabErrorCode.conversionFailed,
          'The bundle has a resource type without a number',
        );
      }
      while (typeNames.length < id) {
        typeNames.add('?${typeNames.length + 1}');
      }
      typeNames[id - 1] = typeName;
      _convertType(packageId, id, entries, addedHere, keys, chunks);
    }

    proto.forEachField((field) {
      if (field != 3) return;
      final type = proto.messageValue;
      final typeName = type.string(2);
      if (typeName == 'styleable' || typeName == 'macro') return;
      final isXmlType = typeName == 'xml' && !hasXmlType;
      addType(
        type.message(1)?.integer(1) ?? 0,
        typeName,
        type,
        isXmlType ? added : const [],
      );
      if (isXmlType) hasXmlType = true;
    });
    if (!hasXmlType) {
      addType(typeNames.length + 1, 'xml', null, added);
    }

    final types = StringPool();
    for (final typeName in typeNames) {
      types.addDistinct(typeName);
    }
    final typePool = Parts();
    types.writeTo(typePool);
    final keyPool = Parts();
    keys.writeTo(keyPool);
    final library = LittleEndian();
    if (libraries.isNotEmpty) {
      _chunk(library, _resTableLibraryType, 12, 12 + libraries.length * 260);
      library.u32(libraries.length);
      for (final entry in libraries.entries) {
        library.u32(entry.key);
        _writePackageName(library, entry.value);
      }
    }
    final header = LittleEndian(_packageHeader);
    _chunk(
      header,
      _resTablePackageType,
      _packageHeader,
      _packageHeader +
          typePool.size +
          keyPool.size +
          library.size +
          chunks.size,
    );
    header.u32(packageId);
    _writePackageName(header, name);
    header.u32(_packageHeader);
    header.u32(0);
    header.u32(_packageHeader + typePool.size);
    header.u32(0);
    header.u32(0);
    final result = Parts()
      ..add(header)
      ..addParts(typePool)
      ..addParts(keyPool)
      ..add(library)
      ..addParts(chunks);
    return result;
  }

  void _convertType(
    int packageId,
    int typeId,
    ProtoMessage? proto,
    List<String> added,
    StringPool keys,
    Parts chunks,
  ) {
    var count = 0;
    if (proto != null) {
      final type = proto;
      type.forEachField((field) {
        if (field == 3) {
          final entry = type.messageValue;
          final id = entry.message(1)?.integer(1) ?? 0;
          if (id + 1 > count) count = id + 1;
        }
      });
    }
    final firstAdded = count;
    count += added.length;
    if (count > 0x10000) {
      throw const AabException(
        AabErrorCode.tooManyResources,
        'The app bundle has too many resources of one type',
      );
    }
    final flags = List<int>.filled(count, 0);
    final byConfig = <ResourceConfig, _Entries>{};

    _Entries entriesFor(ResourceConfig config) {
      final existing = byConfig[config];
      if (existing != null) return existing;
      final created = _Entries(config, count);
      byConfig[config] = created;
      _allEntries.add(created);
      return created;
    }

    if (proto != null) {
      final type = proto;
      type.forEachField((field) {
        if (field != 3) return;
        final entry = type.messageValue;
        var id = 0;
        var key = 0;
        ProtoMessage? visibility;
        entry.forEachField((part) {
          switch (part) {
            case 1:
              id = entry.messageValue.integer(1);
            case 2:
              key = keys.addBytes(entry.bytes, entry.from, entry.to);
            case 3:
              visibility = entry.messageValue;
          }
        });
        final isPublic = visibility?.integer(1) == 2;
        if (isPublic) flags[id] = _specPublic;
        if ((visibility?.integer(4) ?? 0) != 0) {
          flags[id] |= _specStagedApi;
        }
        ResourceConfig? first;
        entry.forEachField((part) {
          if (part != 6) return;
          ProtoMessage? configMessage;
          ProtoMessage? value;
          final configValue = entry.messageValue;
          configValue.forEachField((kind) {
            if (kind == 1) {
              configMessage = configValue.messageValue;
            } else if (kind == 2) {
              value = configValue.messageValue;
            }
          });
          final config = _config(configMessage);
          final previous = first;
          if (previous == null) {
            first = config;
          } else {
            flags[id] |= previous.diff(config);
          }
          final target = entriesFor(config);
          if (target.offsets[id] == _noEntry) {
            _addEntry(target, id, key, isPublic, value);
          }
        });
      });
    }

    for (var i = 0; i < added.length; i++) {
      final id = firstAdded + i;
      final target = entriesFor(_config(null));
      target.offsets[id] = target.data.size;
      target.used++;
      _entryHeader(target.data, 0, keys.add(added[i]));
      target.strings.add(target.data.size + 4);
      _writeValue(
        target.data,
        ValueType.string,
        _strings.add('$addedXmlPath${added[i]}.xml'),
      );
      addedIds.add((packageId << 24) | (typeId << 16) | id);
    }

    final spec = LittleEndian(16 + count * 4);
    _chunk(spec, _resTableTypeSpecType, 16, 16 + count * 4);
    spec.u8(typeId);
    spec.u8(0);
    spec.u16(byConfig.length);
    spec.u32(count);
    for (final flag in flags) {
      spec.u32(flag);
    }
    chunks.add(spec);

    for (final entries in byConfig.values) {
      final isSparse =
          _sparse &&
          entries.used * 100 < count * _sparsePercent &&
          entries.data.size ~/ 4 <= 0xffff;
      final header = LittleEndian(
        _typeHeader + (isSparse ? entries.used : count) * 4,
      );
      header.zeros(_typeHeader);
      for (var id = 0; id < count; id++) {
        final offset = entries.offsets[id];
        if (!isSparse) {
          header.u32(offset);
        } else if (offset != _noEntry) {
          header.u32(id | ((offset ~/ 4) << 16));
        }
      }
      final listed = (header.size - _typeHeader) ~/ 4;
      header.set32(0, _resTableTypeType | (_typeHeader << 16));
      header.set32(4, header.size + entries.data.size);
      header.set32(8, typeId | (isSparse ? _flagSparse << 8 : 0));
      header.set32(12, listed);
      header.set32(16, header.size);
      header.buffer.setRange(
        20,
        20 + ResourceConfig.size,
        entries.config.binary,
      );
      chunks.add(header);
      chunks.add(entries.data);
    }
  }

  ResourceConfig _config(ProtoMessage? message) {
    final key = message?.key() ?? '';
    final existing = _configsByMessage[key];
    if (existing != null) return existing;
    final config = ResourceConfig.of(message);
    if (config.locale.isNotEmpty) locales.add(config.locale);
    final binaryKey = String.fromCharCodes(config.binary);
    final canonical = _configs.putIfAbsent(binaryKey, () => config);
    _configsByMessage[key] = canonical;
    return canonical;
  }

  void _addEntry(
    _Entries entries,
    int id,
    int key,
    bool isPublic,
    ProtoMessage? value,
  ) {
    final data = entries.data;
    entries.offsets[id] = data.size;
    entries.used++;
    ProtoMessage? simple;
    ProtoMessage? compound;
    var isWeak = false;
    if (value != null) {
      value.forEachField((field) {
        switch (field) {
          case 3:
            isWeak = value.intValue != 0;
          case 4:
            simple = value.messageValue;
          case 5:
            compound = value.messageValue;
        }
      });
    }
    final flags = (isPublic ? _entryPublic : 0) | (isWeak ? _entryWeak : 0);
    final map = compound;
    if (map == null) {
      _entryHeader(data, flags, key);
      _addValue(entries, simple);
    } else {
      _addMap(entries, flags | _entryComplex, key, map);
    }
  }

  void _entryHeader(LittleEndian data, int flags, int key) {
    data.u16((flags & _entryComplex) != 0 ? 16 : 8);
    data.u16(flags);
    data.u32(key);
  }

  void _addValue(_Entries entries, ProtoMessage? proto) {
    _item.read(proto);
    final text = _item.text;
    var data = _item.data;
    if (text != null) {
      if (_item.textKind == ItemReader.styledStringField) {
        data = _styledString(text);
      } else {
        data = _string(text);
        entries.strings.add(entries.data.size + 4);
      }
      if (_item.isProtoXml) {
        protoXmlFiles.add(text.string(1));
      }
    }
    _writeValue(entries.data, _item.type, data);
  }

  void _writeValue(LittleEndian data, int type, int value) {
    data.u16(8);
    data.u8(0);
    data.u8(type);
    data.u32(value);
  }

  int _string(ProtoMessage text) {
    var from = 0;
    var to = 0;
    text.forEachField((field) {
      if (field == 1) {
        from = text.from;
        to = text.to;
      }
    });
    return _strings.addBytes(text.bytes, from, to);
  }

  int _styledString(ProtoMessage text) {
    var string = <int>[];
    text.forEachField((field) {
      if (field == 1) {
        string = text.bytes.sublist(text.from, text.to);
      }
    });
    return _strings.addStyled(text.key(), string, () {
      final spans = <int>[];
      text.forEachField((field) {
        if (field == 2) {
          final span = text.messageValue;
          spans.add(_strings.add(span.string(1)));
          spans.add(span.integer(2));
          spans.add(span.integer(3));
        }
      });
      return spans;
    });
  }

  void _addMap(_Entries entries, int flags, int key, ProtoMessage compound) {
    final items = <_MapItem>[];
    var parent = 0;
    compound.forEachField((kind) {
      final content = compound.messageValue;
      switch (kind) {
        case 1:
          _attribute(content, items);
        case 2:
          content.forEachField((part) {
            final item = content.messageValue;
            if (part == 1) parent = item.integer(2);
            if (part == 3) {
              items.add(
                _MapItem(item.message(3)?.integer(2) ?? 0, item.message(4)),
              );
            }
          });
          items.sort((a, b) {
            final order = resourceIdOrder(
              a.key,
            ).compareTo(resourceIdOrder(b.key));
            return order;
          });
        case 4:
          content.forEachField((part) {
            if (part == 1) {
              items.add(
                _MapItem(
                  _arrayKeys + items.length,
                  content.messageValue.message(3),
                ),
              );
            }
          });
        case 5:
          content.forEachField((part) {
            final item = content.messageValue;
            if (part == 1) {
              items.add(
                _MapItem(
                  _pluralKeys + _plurals[item.integer(3)],
                  item.message(4),
                ),
              );
            }
          });
      }
    });
    final data = entries.data;
    _entryHeader(data, flags, key);
    data.u32(parent);
    data.u32(items.length);
    for (final item in items) {
      data.u32(item.key);
      final value = item.value;
      if (value == null) {
        _writeValue(data, item.type, item.data);
      } else {
        _addValue(entries, value);
      }
    }
  }

  void _attribute(ProtoMessage content, List<_MapItem> items) {
    final type = content.integer(1);
    items.add(_MapItem(_attributeType, null, ValueType.dec, type));
    final min = content.integer(2);
    if (min != -0x80000000) {
      items.add(_MapItem(_attributeMin, null, ValueType.dec, min));
    }
    final max = content.integer(3);
    if (max != 0x7fffffff) {
      items.add(_MapItem(_attributeMax, null, ValueType.dec, max));
    }
    content.forEachField((field) {
      if (field != 4) return;
      final symbol = content.messageValue;
      final symbolType = symbol.integer(5);
      items.add(
        _MapItem(
          symbol.message(3)?.integer(2) ?? 0,
          null,
          symbolType == 0 ? ValueType.dec : symbolType,
          symbol.integer(4),
        ),
      );
    });
  }

  static void _chunk(LittleEndian out, int type, int headerSize, int size) {
    if (size > 0x7fffffff) {
      throw const AabException(
        AabErrorCode.resourcesTooLarge,
        'The app resources are too large',
      );
    }
    out.u16(type);
    out.u16(headerSize);
    out.u32(size);
  }

  static void _writePackageName(LittleEndian out, String name) {
    final units = name.codeUnits;
    for (var i = 0; i < 128; i++) {
      out.u16(i < 127 && i < units.length ? units[i] : 0);
    }
  }
}

class _Entries {
  final ResourceConfig config;
  final List<int> offsets;
  final LittleEndian data = LittleEndian();
  final List<int> strings = [];
  int used = 0;

  _Entries(this.config, int count) : offsets = List<int>.filled(count, -1);
}

class _MapItem {
  final int key;
  final ProtoMessage? value;
  final int type;
  final int data;

  const _MapItem(this.key, this.value, [this.type = 0, this.data = 0]);
}
