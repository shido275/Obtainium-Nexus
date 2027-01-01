import 'dart:typed_data';

import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/aab/aab_proto.dart';
import 'package:obtainium/nexus/aab/aab_resources.dart';

// Binary XML conversion follows the GPL-3.0 XFiles AAB installer
// implementation by the Local1st XFiles contributors, ported to Dart.

class XmlNamespace {
  final String prefix;
  final String uri;
  final int line;

  const XmlNamespace(this.prefix, this.uri, this.line);
}

class XmlAttribute {
  final String namespace;
  final String name;
  final int id;
  String? text;
  int type = ValueType.string;
  int data = 0;

  XmlAttribute(this.namespace, this.name, this.id);

  bool get isTrue =>
      type == ValueType.string ? (text?.toLowerCase() == 'true') : data != 0;

  int? get intValue =>
      type == ValueType.string ? int.tryParse(text ?? '') : data;

  void setText(String value) {
    text = value;
    type = ValueType.string;
    data = 0;
  }

  void setValue(int type, int data) {
    text = null;
    this.type = type;
    this.data = data;
  }

  void setBool(bool value) => setValue(ValueType.boolean, value ? -1 : 0);

  void setFrom(XmlAttribute other) {
    text = other.text;
    type = other.type;
    data = other.data;
  }
}

class XmlText {
  final String text;
  final int line;

  const XmlText(this.text, this.line);
}

class XmlElement {
  static const String android = 'http://schemas.android.com/apk/res/android';
  static const String _tools = 'http://schemas.android.com/tools';
  static const int _maxDepth = 100;

  String namespace;
  String name;
  int line;
  final List<XmlNamespace> namespaces = [];
  final List<XmlAttribute> attributes = [];
  final List<Object> children = [];

  XmlElement(this.namespace, this.name, [this.line = 0]);

  List<XmlElement> get elements => children.whereType<XmlElement>().toList();

  XmlElement? child(String name) {
    for (final element in children) {
      if (element is XmlElement && element.name == name) return element;
    }
    return null;
  }

  XmlElement childOrNew(String name) {
    final existing = child(name);
    if (existing != null) return existing;
    final created = XmlElement('', name);
    children.add(created);
    return created;
  }

  XmlAttribute? attribute(String name) {
    for (final attribute in attributes) {
      if (attribute.name == name) return attribute;
    }
    return null;
  }

  XmlAttribute? attributeById(int id) {
    for (final attribute in attributes) {
      if (attribute.id == id) return attribute;
    }
    return null;
  }

  XmlAttribute attributeOrNew(String name, [int id = 0]) {
    for (final attribute in attributes) {
      if (id != 0
          ? attribute.id == id
          : attribute.name == name && attribute.namespace.isEmpty) {
        return attribute;
      }
    }
    final created = XmlAttribute(id != 0 ? android : '', name, id);
    attributes.add(created);
    return created;
  }

  static XmlElement parse(ProtoMessage node, [int depth = 0]) {
    if (depth == _maxDepth) {
      throw const AabException(
        AabErrorCode.damagedProtobuf,
        'An XML file in the bundle is nested too deeply',
      );
    }
    final source = node.message(1);
    if (source == null) {
      throw const AabException(
        AabErrorCode.damagedProtobuf,
        'The bundle has a damaged XML file',
      );
    }
    final element = XmlElement('', '', node.message(3)?.integer(1) ?? 0);
    final item = ItemReader();
    source.forEachField((field) {
      switch (field) {
        case 1:
          final namespace = source.messageValue;
          final uri = namespace.string(2);
          if (uri != _tools) {
            element.namespaces.add(
              XmlNamespace(
                namespace.string(1),
                uri,
                namespace.message(3)?.integer(1) ?? element.line,
              ),
            );
          }
        case 2:
          element.namespace = source.stringValue;
        case 3:
          element.name = source.stringValue;
        case 4:
          final attribute = _parseAttribute(source.messageValue, item);
          if (attribute.namespace != _tools) element.attributes.add(attribute);
        case 5:
          final child = source.messageValue;
          if (child.message(1) != null) {
            element.children.add(parse(child, depth + 1));
          } else {
            final text = child.string(2);
            final trimmed = _trimSpace(text);
            if (trimmed.isNotEmpty) {
              final before = _isSpace(text.codeUnitAt(0)) ? ' ' : '';
              final after = _isSpace(text.codeUnitAt(text.length - 1))
                  ? ' '
                  : '';
              element.children.add(
                XmlText(
                  before + trimmed + after,
                  child.message(3)?.integer(1) ?? 0,
                ),
              );
            }
          }
      }
    });
    return element;
  }

  static XmlAttribute _parseAttribute(ProtoMessage source, ItemReader item) {
    var namespace = '';
    var name = '';
    var value = '';
    var id = 0;
    ProtoMessage? compiled;
    source.forEachField((field) {
      switch (field) {
        case 1:
          namespace = source.stringValue;
        case 2:
          name = source.stringValue;
        case 3:
          value = source.stringValue;
        case 5:
          id = source.intValue;
        case 6:
          compiled = source.messageValue;
      }
    });
    final attribute = XmlAttribute(namespace, name, id);
    if (compiled == null) {
      attribute.setText(_unescape(value));
    } else {
      item.read(compiled);
      final text = item.text;
      if (text != null) {
        attribute.setText(text.string(1));
      } else {
        attribute.setValue(item.type, item.data);
      }
    }
    return attribute;
  }

  static String _unescape(String source) {
    if (!source.contains('\\')) return source;
    final text = StringBuffer();
    var at = 0;
    while (at < source.length) {
      final char = source[at++];
      if (char != '\\') {
        text.write(char);
        continue;
      }
      if (at >= source.length) break;
      final escaped = source[at++];
      if (escaped == 'n') {
        text.write('\n');
      } else if (escaped == 't') {
        text.write('\t');
      } else if (escaped == 'u') {
        final end = at + 4 < source.length ? at + 4 : source.length;
        final digits = source.substring(at, end);
        if (digits.isEmpty || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(digits)) {
          break;
        }
        text.writeCharCode(int.parse(digits, radix: 16));
        at += digits.length;
      } else {
        text.write(escaped);
      }
    }
    return text.toString();
  }

  static bool _isSpace(int code) =>
      code == 0x20 || (code >= 0x09 && code <= 0x0d);

  static String _trimSpace(String text) {
    var start = 0;
    var end = text.length;
    while (start < end && _isSpace(text.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isSpace(text.codeUnitAt(end - 1))) {
      end--;
    }
    return text.substring(start, end);
  }
}

class BinaryXml {
  static const int _none = -1;
  static const int _idAttribute = 0x010100d0;
  static const int _resXmlType = 0x0003;
  static const int _startNamespace = 0x0100;
  static const int _endNamespace = 0x0101;
  static const int _startElement = 0x0102;
  static const int _endElement = 0x0103;
  static const int _cdata = 0x0104;
  static const int _resourceMap = 0x0180;

  static Uint8List encode(XmlElement root, {bool utf16 = false}) {
    final strings = StringPool(utf16);
    final ids = <(int, String), int>{};
    _collectIds(root, ids);
    final sorted = ids.keys.toList()
      ..sort((a, b) => resourceIdOrder(a.$1).compareTo(resourceIdOrder(b.$1)));
    for (final name in sorted) {
      ids[name] = strings.addDistinct(name.$2);
    }
    final nodes = LittleEndian(4096);
    _element(root, nodes, strings, ids);
    final pool = Parts();
    strings.writeTo(pool);
    final size =
        8 +
        pool.size +
        (sorted.isEmpty ? 0 : 8 + sorted.length * 4) +
        nodes.size;
    final file = Parts();
    final header = LittleEndian(8)
      ..u16(_resXmlType)
      ..u16(8)
      ..u32(size);
    file.add(header);
    file.addParts(pool);
    if (sorted.isNotEmpty) {
      final map = LittleEndian(8 + sorted.length * 4)
        ..u16(_resourceMap)
        ..u16(8)
        ..u32(8 + sorted.length * 4);
      for (final name in sorted) {
        map.u32(name.$1);
      }
      file.add(map);
    }
    file.add(nodes);
    return file.toBytes();
  }

  static void _collectIds(XmlElement element, Map<(int, String), int> ids) {
    for (final attribute in element.attributes) {
      if (attribute.id != 0) ids[(attribute.id, attribute.name)] = 0;
    }
    for (final child in element.children) {
      if (child is XmlElement) _collectIds(child, ids);
    }
  }

  static void _element(
    XmlElement element,
    LittleEndian out,
    StringPool strings,
    Map<(int, String), int> ids,
  ) {
    int string(String text) => text.isEmpty ? _none : strings.add(text);
    for (final namespace in element.namespaces) {
      _node(out, _startNamespace, 24, namespace.line);
      out.u32(strings.add(namespace.prefix));
      out.u32(strings.add(namespace.uri));
    }
    final attributes = element.attributes.toList()
      ..sort((a, b) {
        final aZero = a.id == 0 ? 1 : 0;
        final bZero = b.id == 0 ? 1 : 0;
        if (aZero != bZero) return aZero.compareTo(bZero);
        final order = resourceIdOrder(a.id).compareTo(resourceIdOrder(b.id));
        if (order != 0) return order;
        final namespace = a.namespace.compareTo(b.namespace);
        if (namespace != 0) return namespace;
        return a.name.compareTo(b.name);
      });
    _node(out, _startElement, 36 + attributes.length * 20, element.line);
    out.u32(string(element.namespace));
    out.u32(strings.add(element.name));
    out.u16(20);
    out.u16(20);
    out.u16(attributes.length);
    out.u16(attributes.indexWhere((a) => a.id == _idAttribute) + 1);
    for (final name in const ['class', 'style']) {
      out.u16(
        attributes.indexWhere((a) => a.name == name && a.namespace.isEmpty) + 1,
      );
    }
    for (final attribute in attributes) {
      final text = attribute.text == null ? null : strings.add(attribute.text!);
      out.u32(string(attribute.namespace));
      out.u32(
        ids[(attribute.id, attribute.name)] ?? strings.add(attribute.name),
      );
      out.u32(text ?? _none);
      out.u16(8);
      out.u8(0);
      out.u8(attribute.type);
      out.u32(text ?? attribute.data);
    }
    for (final child in element.children) {
      if (child is XmlElement) {
        _element(child, out, strings, ids);
      } else if (child is XmlText) {
        _node(out, _cdata, 28, child.line);
        out.u32(strings.add(child.text));
        out.u16(8);
        out.u8(0);
        out.u8(ValueType.nullValue);
        out.u32(0);
      }
    }
    _node(out, _endElement, 24, element.line);
    out.u32(string(element.namespace));
    out.u32(strings.add(element.name));
    for (final namespace in element.namespaces.reversed) {
      _node(out, _endNamespace, 24, namespace.line);
      out.u32(strings.add(namespace.prefix));
      out.u32(strings.add(namespace.uri));
    }
  }

  static void _node(LittleEndian out, int type, int size, int line) {
    out.u16(type);
    out.u16(16);
    out.u32(size);
    out.u32(line);
    out.u32(_none);
  }
}
