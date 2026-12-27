import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/aab/aab_proto.dart';

// Bundle configuration and asset targeting follow the GPL-3.0 XFiles AAB
// installer implementation by the Local1st XFiles contributors.

enum BundleDimension {
  countries('countries', 7, 1015007),
  tier('tier', 6, 1013002),
  group('group', 9, 1018000),
  textures('tcf', 4, 10002);

  final String key;
  final int number;
  final int since;

  const BundleDimension(this.key, this.number, this.since);
}

class BundleSplit {
  final bool stripsSuffix;
  final String defaultValue;

  const BundleSplit(this.stripsSuffix, this.defaultValue);
}

class BundleConfig {
  static const int _alignment64K = 3;
  static const int _sparseFromSdk32 = 2;
  static const int _sparseDisabled = 3;
  static const int _assetPacksCompressed = 2;
  static const int _maxInt = 0x7fffffff;

  static const Set<String> oldStoredExtensions = {
    '3g2',
    '3gp',
    '3gpp',
    '3gpp2',
    'aac',
    'amr',
    'awb',
    'gif',
    'imy',
    'jet',
    'jpeg',
    'jpg',
    'm4a',
    'm4v',
    'mid',
    'midi',
    'mkv',
    'mp2',
    'mp3',
    'mp4',
    'mpeg',
    'mpg',
    'ogg',
    'png',
    'rtttl',
    'smf',
    'wav',
    'webm',
    'wma',
    'wmv',
    'xmf',
  };

  late final int version;
  late final bool isApp;
  late final bool _storesNativeLibraries;
  late final int nativeLibraryAlignment;
  late final int _firstSdkWithStoredDex;
  late final bool _sparseResources;
  late final bool storesAssetPacks;
  late final bool addsLocaleConfig;
  late final Map<BundleDimension, BundleSplit> splits;
  final Set<String> _storedPaths = {};
  final List<_Ending> _storedEndings = [];
  final List<RegExp> _storedPatterns = [];

  BundleConfig(ProtoMessage message) {
    final versionText = message.message(1)?.string(2) ?? '';
    if (versionText.isEmpty) {
      version = _maxInt;
    } else {
      final parts = versionText
          .split('-')
          .first
          .split('.')
          .map((part) => int.tryParse(part) ?? 0)
          .toList();
      var sum = 0;
      for (var i = 0; i < 3; i++) {
        sum = sum * 1000 + (i < parts.length ? parts[i] : 0);
      }
      version = sum;
    }
    isApp = message.integer(8) == 0;
    final optimizations = message.message(2);
    final nativeLibraries = optimizations?.message(2);
    final dexFiles = optimizations?.message(3);
    final compression = message.message(3);
    _storesNativeLibraries = nativeLibraries != null
        ? nativeLibraries.integer(1) != 0
        : version >= 6000;
    nativeLibraryAlignment = nativeLibraries?.integer(2) == _alignment64K
        ? 1 << 16
        : 1 << 14;
    if (dexFiles != null) {
      if (dexFiles.integer(1) == 0) {
        _firstSdkWithStoredDex = _maxInt;
      } else {
        final mode = dexFiles.integer(2);
        _firstSdkWithStoredDex = mode == 1 ? 31 : (mode == 3 ? 33 : 29);
      }
    } else if (version >= 1016000) {
      _firstSdkWithStoredDex = 29;
    } else if (version >= 1011003) {
      _firstSdkWithStoredDex = 31;
    } else {
      _firstSdkWithStoredDex = _maxInt;
    }
    final sparseMode = optimizations?.message(5)?.integer(1) ?? 0;
    _sparseResources = sparseMode == _sparseDisabled
        ? false
        : sparseMode == _sparseFromSdk32
        ? true
        : version >= 1018003;
    storesAssetPacks = (compression?.integer(2) ?? 0) != _assetPacksCompressed;
    addsLocaleConfig = (message.message(9)?.integer(1) ?? 0) != 0;

    final splitMap = <BundleDimension, BundleSplit>{};
    for (final dimension in BundleDimension.values) {
      if (version >= dimension.since) {
        splitMap[dimension] = const BundleSplit(false, '');
      }
    }
    final dimensions = optimizations?.message(1);
    if (dimensions != null) {
      final config = dimensions;
      config.forEachField((field) {
        if (field != 1) return;
        final split = config.messageValue;
        final number = split.integer(1);
        BundleDimension? dimension;
        for (final known in BundleDimension.values) {
          if (known.number == number) {
            dimension = known;
            break;
          }
        }
        if (dimension == null) return;
        if (split.integer(2) != 0) {
          splitMap.remove(dimension);
        } else {
          final suffix = split.message(3);
          splitMap[dimension] = BundleSplit(
            (suffix?.integer(1) ?? 0) != 0,
            suffix?.string(2) ?? '',
          );
        }
      });
    }
    splits = splitMap;

    if (compression != null) {
      final comp = compression;
      comp.forEachField((field) {
        if (field != 1) return;
        final glob = comp.stringValue;
        final ending = _Ending.of(glob);
        if (ending != null) {
          _storedEndings.add(ending);
        } else if (!glob.contains(RegExp(r'[*?\[\]{}\\]'))) {
          _storedPaths.add(glob);
        } else {
          _storedPatterns.add(_globToRegExp(glob));
        }
      });
    }
  }

  bool storesNativeLibraries(int sdk, bool isInternalOnly) =>
      _storesNativeLibraries && (sdk >= 28 || isInternalOnly);

  bool storesDex(int sdk) => sdk >= _firstSdkWithStoredDex;

  bool usesSparseResources(int sdk) => _sparseResources && sdk >= 32;

  bool storesPath(String path) {
    if (_storedPaths.contains(path) ||
        _storedEndings.any((ending) => ending.matches(path))) {
      return true;
    }
    final slash = path.lastIndexOf('/');
    final fileName = slash < 0 ? path : path.substring(slash + 1);
    final dot = fileName.lastIndexOf('.');
    final extension = dot < 0 ? '' : fileName.substring(dot + 1);
    if (version < 7003 && oldStoredExtensions.contains(extension)) {
      return true;
    }
    if (_storedPatterns.isEmpty) return false;
    return _storedPatterns.any((pattern) => pattern.hasMatch(path));
  }

  static RegExp _globToRegExp(String glob) => RegExp('^${_globSource(glob)}\$');

  static String _globSource(String glob) {
    final out = StringBuffer();
    var at = 0;
    while (at < glob.length) {
      final char = glob[at];
      if (char == '*') {
        if (at + 1 < glob.length && glob[at + 1] == '*') {
          out.write('.*');
          at += 2;
          while (at < glob.length && glob[at] == '*') {
            at++;
          }
        } else {
          out.write('[^/]*');
          at++;
        }
      } else if (char == '?') {
        out.write('[^/]');
        at++;
      } else if (char == '[') {
        final end = glob.indexOf(']', at + 1);
        if (end <= at + 1) {
          out.write(r'\[');
          at++;
          continue;
        }
        var body = glob.substring(at + 1, end);
        if (body.startsWith('!')) {
          body = '^${body.substring(1)}';
        }
        out.write('[$body]');
        at = end + 1;
      } else if (char == '{') {
        var depth = 1;
        var end = at + 1;
        while (end < glob.length && depth > 0) {
          if (glob[end] == '{') depth++;
          if (glob[end] == '}') depth--;
          if (depth > 0) end++;
        }
        if (end >= glob.length) {
          out.write(r'\{');
          at++;
          continue;
        }
        final choices = _splitChoices(glob.substring(at + 1, end));
        out.write('(?:');
        out.write(choices.map(_globSource).join('|'));
        out.write(')');
        at = end + 1;
      } else if (char == '\\') {
        if (at + 1 < glob.length) {
          out.write(RegExp.escape(glob[at + 1]));
          at += 2;
        } else {
          out.write(r'\\');
          at++;
        }
      } else {
        out.write(RegExp.escape(char));
        at++;
      }
    }
    return out.toString();
  }

  static List<String> _splitChoices(String body) {
    final choices = <String>[];
    var depth = 0;
    var start = 0;
    for (var i = 0; i < body.length; i++) {
      final char = body[i];
      if (char == '{') depth++;
      if (char == '}') depth--;
      if (char == ',' && depth == 0) {
        choices.add(body.substring(start, i));
        start = i + 1;
      }
    }
    choices.add(body.substring(start));
    return choices;
  }
}

class _Ending {
  final List<String> choices;
  final bool inFolder;

  const _Ending(this.choices, this.inFolder);

  bool matches(String path) {
    final start = path.length - choices.length;
    if (start < 0 || (inFolder && !path.contains('/'))) return false;
    for (var i = choices.length - 1; i >= 0; i--) {
      if (!choices[i].contains(path[start + i])) return false;
    }
    return true;
  }

  static _Ending? of(String glob) {
    final inFolder = glob.startsWith('**/*');
    final prefix = inFolder ? '**/*' : '**';
    if (!glob.startsWith(prefix)) return null;
    final rest = glob.substring(prefix.length);
    final choices = <String>[];
    var at = 0;
    while (at < rest.length) {
      final char = rest[at++];
      if (char == '[') {
        final end = rest.indexOf(']', at);
        if (end <= at) return null;
        final set = rest.substring(at, end);
        if (set.contains(RegExp(r'[!^\-\[\\/]'))) return null;
        choices.add(set);
        at = end + 1;
      } else {
        if ('*?]{}\\'.contains(char) || (char == '/' && inFolder)) return null;
        choices.add(char);
      }
    }
    return _Ending(choices, inFolder);
  }
}

class TargetedFolders {
  static const String _assets = 'assets/';

  final BundleConfig _config;
  final AabDeviceProfile _device;
  final Map<String, _Folder> _folders = {};
  final Map<String, Map<BundleDimension, String?>> _chosen = {};

  TargetedFolders(Iterable<String> paths, this._config, this._device) {
    final variants = <String, Map<String, Map<BundleDimension, String>>>{};
    for (final path in paths) {
      if (!path.startsWith(_assets) ||
          !_config.splits.keys.any((dim) => path.contains('#${dim.key}_'))) {
        continue;
      }
      _foldersOf(path, (folder) {
        _folders.putIfAbsent(folder, () => _parse(folder));
      });
    }
    final targeted = _folders.values
        .where((folder) => folder.suffixes.isNotEmpty)
        .map((folder) => folder.path)
        .toSet();
    if (targeted.isNotEmpty) {
      for (final path in paths) {
        if (!path.startsWith(_assets)) continue;
        _foldersOf(path, (name) {
          _Folder? folder = _folders[name];
          if (folder == null) {
            if (!targeted.contains(name)) return;
            folder = _Folder(name, const {});
          }
          if (!targeted.contains(folder.path)) return;
          final byKey = variants.putIfAbsent(folder.path, () => {});
          byKey[_suffixKey(folder.suffixes)] = folder.suffixes;
        });
      }
    }
    for (final entry in variants.entries) {
      _chosen[entry.key] = _choose(entry.value.values);
    }
  }

  String? pathInApk(String path) {
    if (_chosen.isEmpty) return path;
    final result = StringBuffer(_assets);
    var skip = false;
    _foldersOf(path, (name) {
      if (skip) return;
      final folder = _folders[name] ?? _Folder(name, const {});
      final choice = _chosen[folder.path];
      if (choice != null &&
          choice.entries.any(
            (entry) => folder.suffixes[entry.key] != entry.value,
          )) {
        skip = true;
        return;
      }
      var part = _afterLastSlash(name);
      for (final entry in folder.suffixes.entries) {
        if (_config.splits[entry.key]!.stripsSuffix) {
          part = part.replaceAll('#${entry.key.key}_${entry.value}', '');
        }
      }
      result.write(part);
      result.write('/');
    });
    if (skip) return null;
    result.write(_afterLastSlash(path));
    return result.toString();
  }

  static void _foldersOf(String path, void Function(String) action) {
    var end = path.indexOf('/', _assets.length);
    while (end > 0) {
      action(path.substring(0, end));
      end = path.indexOf('/', end + 1);
    }
  }

  _Folder _parse(String folder) {
    final suffixes = <BundleDimension, String>{};
    var part = _afterLastSlash(folder);
    final pieces = part.split('#');
    for (final suffix in pieces.skip(1)) {
      BundleDimension? dimension;
      for (final key in _config.splits.keys) {
        if (suffix.startsWith('${key.key}_')) {
          dimension = key;
          break;
        }
      }
      if (dimension == null) continue;
      suffixes[dimension] = suffix.substring(dimension.key.length + 1);
      part = part.replaceAll('#$suffix', '');
    }
    final slash = folder.lastIndexOf('/');
    final parent = slash < 0 ? folder : folder.substring(0, slash);
    return _Folder('$parent/$part', suffixes);
  }

  Map<BundleDimension, String?> _choose(
    Iterable<Map<BundleDimension, String>> variants,
  ) {
    final result = <BundleDimension, String?>{};
    var left = variants.toList();
    for (final dimension in _config.splits.keys) {
      if (left.every((variant) => !variant.containsKey(dimension))) continue;
      final values = <String>{};
      for (final variant in left) {
        final value = variant[dimension];
        if (value != null) values.add(value);
      }
      final hasPlain = left.any((variant) => !variant.containsKey(dimension));
      final value = _chooseValue(dimension, values, hasPlain);
      result[dimension] = value;
      left = left.where((variant) => variant[dimension] == value).toList();
    }
    return result;
  }

  String? _chooseValue(
    BundleDimension dimension,
    Set<String> values,
    bool hasPlain,
  ) {
    if (dimension == BundleDimension.textures) {
      for (final format in _device.textureFormats) {
        if (values.contains(format)) return format;
      }
    }
    if (hasPlain) return null;
    final defaultValue = _config.splits[dimension]!.defaultValue;
    for (final candidate in [defaultValue, '0', 'other']) {
      if (values.contains(candidate)) return candidate;
    }
    final sorted = values.toList()..sort();
    return sorted.isEmpty ? null : sorted.first;
  }

  static String _suffixKey(Map<BundleDimension, String> suffixes) {
    final entries = suffixes.entries.toList()
      ..sort((a, b) => a.key.index.compareTo(b.key.index));
    return entries
        .map((entry) => '${entry.key.index}=${entry.value}')
        .join('\u0000');
  }

  static String _afterLastSlash(String value) {
    final index = value.lastIndexOf('/');
    return index < 0 ? value : value.substring(index + 1);
  }

  static String beforeLastSlash(String value) {
    final index = value.lastIndexOf('/');
    return index < 0 ? value : value.substring(0, index);
  }
}

class _Folder {
  final String path;
  final Map<BundleDimension, String> suffixes;

  const _Folder(this.path, this.suffixes);
}
