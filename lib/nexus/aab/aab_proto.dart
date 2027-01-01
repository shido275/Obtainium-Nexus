import 'dart:convert';
import 'dart:typed_data';

import 'package:obtainium/nexus/aab/aab_models.dart';

class LittleEndian {
  Uint8List _bytes;
  int _size = 0;

  LittleEndian([int capacity = 256])
    : _bytes = Uint8List(capacity < 0 ? 0 : capacity);

  int get size => _size;
  Uint8List get buffer => _bytes;

  void u8(int value) {
    _room(1);
    _bytes[_size++] = value & 0xff;
  }

  void u16(int value) {
    _room(2);
    _bytes[_size] = value & 0xff;
    _bytes[_size + 1] = (value >> 8) & 0xff;
    _size += 2;
  }

  void u32(int value) {
    _room(4);
    _put(_size, value);
    _size += 4;
  }

  void u64(int value) {
    u32(value & 0xffffffff);
    u32((value >> 32) & 0xffffffff);
  }

  void appendBytes(List<int> from, [int offset = 0, int? length]) {
    final count = length ?? (from.length - offset);
    _room(count);
    _bytes.setRange(_size, _size + count, from, offset);
    _size += count;
  }

  void appendBuffer(LittleEndian other) {
    appendBytes(other._bytes, 0, other._size);
  }

  void zeros(int count) {
    if (count <= 0) return;
    _room(count);
    _bytes.fillRange(_size, _size + count, 0);
    _size += count;
  }

  void align4() => zeros((-_size) & 3);

  void set32(int at, int value) => _put(at, value);

  int get32(int at) {
    final b = _bytes;
    return (b[at] & 0xff) |
        ((b[at + 1] & 0xff) << 8) |
        ((b[at + 2] & 0xff) << 16) |
        ((b[at + 3] & 0xff) << 24);
  }

  Uint8List toBytes() => Uint8List.fromList(_bytes.sublist(0, _size));

  Uint8List view() => Uint8List.sublistView(_bytes, 0, _size);

  void _put(int at, int value) {
    _bytes[at] = value & 0xff;
    _bytes[at + 1] = (value >> 8) & 0xff;
    _bytes[at + 2] = (value >> 16) & 0xff;
    _bytes[at + 3] = (value >> 24) & 0xff;
  }

  void _room(int count) {
    if (count <= _bytes.length - _size) return;
    final needed = _size + count;
    if (needed < 0) {
      throw const AabException(
        AabErrorCode.resourcesTooLarge,
        'The converted file is too large',
      );
    }
    var capacity = _bytes.isEmpty ? 256 : _bytes.length;
    while (capacity < needed) {
      capacity = capacity * 2;
      if (capacity < 0) {
        capacity = needed;
        break;
      }
    }
    final grown = Uint8List(capacity);
    grown.setRange(0, _size, _bytes);
    _bytes = grown;
  }
}

class Parts {
  final List<LittleEndian> _parts = [];

  int get size {
    var total = 0;
    for (final part in _parts) {
      total += part.size;
    }
    return total;
  }

  void add(LittleEndian part) {
    _parts.add(part);
  }

  void addParts(Parts other) {
    _parts.addAll(other._parts);
  }

  Uint8List toBytes() {
    final builder = BytesBuilder(copy: false);
    for (final part in _parts) {
      builder.add(Uint8List.sublistView(part.buffer, 0, part.size));
    }
    return builder.takeBytes();
  }
}

class ProtoMessage {
  final List<int> bytes;
  final int start;
  final int end;
  int _position;
  int _number = 0;
  int _field = 0;
  int _from = 0;
  int _to = 0;

  ProtoMessage(this.bytes, [this.start = 0, int? end])
    : end = end ?? bytes.length,
      _position = start;

  int get field => _field;
  int get from => _from;
  int get to => _to;

  int get intValue => _number.toSigned(32);

  String get stringValue {
    final slice = bytes is Uint8List
        ? Uint8List.sublistView(bytes as Uint8List, _from, _to)
        : bytes.sublist(_from, _to);
    return utf8.decode(slice, allowMalformed: true);
  }

  ProtoMessage get messageValue => ProtoMessage(bytes, _from, _to);

  bool next() {
    if (_position >= end) return false;
    final tag = _varint();
    _field = tag >> 3;
    _from = 0;
    _to = 0;
    switch (tag & 7) {
      case 0:
        _number = _varint();
      case 1:
        _number = _fixed(8);
      case 2:
        final length = _varint();
        if (length < 0 || length > end - _position) {
          throw damagedProtobuf();
        }
        _from = _position;
        _to = _position + length;
        _position = _to;
      case 5:
        _number = _fixed(4);
      default:
        throw damagedProtobuf();
    }
    return true;
  }

  void rewind() {
    _position = start;
  }

  void forEachField(void Function(int field) action) {
    rewind();
    while (next()) {
      action(_field);
    }
  }

  ProtoMessage? message(int field) {
    ProtoMessage? result;
    forEachField((current) {
      if (current == field) result = messageValue;
    });
    return result;
  }

  int integer(int field) {
    var result = 0;
    forEachField((current) {
      if (current == field) result = intValue;
    });
    return result;
  }

  String string(int field) {
    var result = '';
    forEachField((current) {
      if (current == field) result = stringValue;
    });
    return result;
  }

  String key() {
    final slice = bytes is Uint8List
        ? Uint8List.sublistView(bytes as Uint8List, start, end)
        : bytes.sublist(start, end);
    return String.fromCharCodes(slice);
  }

  int _varint() {
    var result = 0;
    var shift = 0;
    while (shift < 64) {
      if (_position >= end) throw damagedProtobuf();
      final byte = bytes[_position++];
      result |= (byte & 0x7f) << shift;
      if ((byte & 0x80) == 0) return result;
      shift += 7;
    }
    throw damagedProtobuf();
  }

  int _fixed(int size) {
    if (end - _position < size) throw damagedProtobuf();
    var result = 0;
    for (var i = 0; i < size; i++) {
      result |= bytes[_position++] << (8 * i);
    }
    return result;
  }

  static AabException damagedProtobuf() => const AabException(
    AabErrorCode.damagedProtobuf,
    'The bundle has a damaged protobuf file',
  );

  void clear() {
    _position = start;
  }
}

int resourceIdOrder(int id) {
  final packageId = (id >> 24) & 0xff;
  final order = packageId < 2 ? 1 - packageId : packageId;
  return order * 0x1000000 + (id & 0xffffff);
}
