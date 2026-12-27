import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:obtainium/nexus/aab/aab_binary_xml.dart';
import 'package:obtainium/nexus/aab/aab_bundle_config.dart';
import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/aab/aab_proto.dart';
import 'package:obtainium/nexus/aab/aab_resources.dart';
import 'package:obtainium/nexus/aab/aab_signing.dart';

// The conversion rules follow the GPL-3.0 XFiles AAB installer implementation
// by the Local1st XFiles contributors, ported to Dart.

const int _androidName = 0x01010003;
const int _androidHasCode = 0x0101000c;
const int _androidResource = 0x01010025;
const int _androidMinSdk = 0x0101020c;
const int _androidVersionCode = 0x0101021b;
const int _androidInstallLocation = 0x010102b7;
const int _androidTargetSdk = 0x01010270;
const int _androidExtractNativeLibs = 0x010104ea;
const int _androidSplitName = 0x01010549;
const int _androidIsFeatureSplit = 0x0101055b;
const int _androidVersionCodeMajor = 0x01010576;
const int _androidLocaleConfig = 0x0101065b;
const int _maxInMemory = 512 << 20;
const String _manifestPath = 'manifest/AndroidManifest.xml';
const String _manifestInApk = 'AndroidManifest.xml';
const String _tableInApk = 'resources.arsc';
const Set<String> _assetPacks = {'asset-pack', 'ai-pack'};

class _Archive {
  final InputFileStream stream;
  final Map<String, ArchiveFile> files;

  _Archive(this.stream, this.files);

  static _Archive open(String path) {
    final file = File(path);
    if (!file.existsSync()) {
      throw const AabException(
        AabErrorCode.inputNotFound,
        'The bundle file was not found',
      );
    }
    final lower = path.toLowerCase();
    if (lower.endsWith('.apk') ||
        lower.endsWith('.xapk') ||
        lower.endsWith('.apks')) {
      throw const AabException(
        AabErrorCode.unsupportedInput,
        'This is not an .aab file',
      );
    }
    try {
      final header = file.openSync();
      final magic = header.readSync(4);
      header.closeSync();
      final isZip =
          magic.length == 4 &&
          magic[0] == 0x50 &&
          magic[1] == 0x4b &&
          (magic[2] == 0x03 && magic[3] == 0x04 ||
              magic[2] == 0x05 && magic[3] == 0x06 ||
              magic[2] == 0x07 && magic[3] == 0x08);
      if (!isZip) {
        throw const AabException(
          AabErrorCode.invalidArchive,
          'The file is not a ZIP archive',
        );
      }
    } on AabException {
      rethrow;
    } on FileSystemException catch (error) {
      throw AabException(AabErrorCode.readFailed, error.toString());
    }
    InputFileStream? stream;
    try {
      stream = InputFileStream(path);
      final archive = ZipDecoder().decodeStream(stream, verify: false);
      final files = <String, ArchiveFile>{};
      for (final entry in archive) {
        if (!entry.isFile) continue;
        final name = entry.name.replaceAll('\\', '/');
        if (name.startsWith('/')) continue;
        if (name.split('/').contains('..')) continue;
        files[name] = entry;
      }
      return _Archive(stream, files);
    } catch (error) {
      stream?.closeSync();
      throw AabException(AabErrorCode.invalidArchive, error.toString());
    }
  }

  Uint8List? readOptional(String name, {int maxBytes = _maxInMemory}) {
    final entry = files[name];
    if (entry == null) return null;
    return _readEntry(entry, maxBytes);
  }

  Uint8List read(String name, {int maxBytes = _maxInMemory}) {
    final entry = files[name];
    if (entry == null) {
      throw AabException(AabErrorCode.damagedProtobuf, 'Missing $name');
    }
    return _readEntry(entry, maxBytes);
  }

  Uint8List _readEntry(ArchiveFile entry, int maxBytes) {
    try {
      if (entry.size > maxBytes) {
        throw const AabException(
          AabErrorCode.resourcesTooLarge,
          'The app bundle has a file that is too large to convert',
        );
      }
      final bytes = entry.readBytes();
      if (bytes == null) {
        throw const AabException(
          AabErrorCode.invalidArchive,
          'A file in the bundle could not be read',
        );
      }
      return bytes;
    } on AabException {
      rethrow;
    } catch (error) {
      throw AabException(AabErrorCode.invalidArchive, error.toString());
    } finally {
      entry.clear();
    }
  }

  void close() {
    try {
      stream.closeSync();
    } catch (_) {}
  }
}

class _Module {
  final String name;
  final Map<String, String> files = {};
  late XmlElement manifest;
  bool isAssetPack = false;
  Set<String>? _abis;

  _Module(this.name);

  Set<String> get abis {
    final cached = _abis;
    if (cached != null) return cached;
    final result = <String>{};
    for (final path in files.keys) {
      if (!path.startsWith('lib/')) continue;
      final rest = path.substring(4);
      final slash = rest.indexOf('/');
      if (slash <= 0) continue;
      result.add(rest.substring(0, slash));
    }
    _abis = result;
    return result;
  }
}

class _LoadedBundle {
  final _Archive archive;
  final BundleConfig config;
  final Map<String, String> metadata;
  final Map<String, _Module> modules;
  final _Module base;

  _LoadedBundle(
    this.archive,
    this.config,
    this.metadata,
    this.modules,
    this.base,
  );
}

_LoadedBundle _loadBundle(_Archive archive, AabDeviceProfile device) {
  final metadata = <String, String>{};
  final moduleFiles = <String, Map<String, String>>{};
  archive.files.forEach((name, entry) {
    final slash = name.indexOf('/');
    if (slash < 0) {
      metadata[name] = name;
      return;
    }
    final folder = name.substring(0, slash);
    if (folder.isEmpty || folder == 'BUNDLE-METADATA' || folder == 'META-INF') {
      metadata[name] = name;
      return;
    }
    moduleFiles.putIfAbsent(
      folder,
      () => <String, String>{},
    )[name.substring(slash + 1)] = name;
  });
  final configPath = metadata['BundleConfig.pb'];
  if (configPath == null) {
    throw const AabException(
      AabErrorCode.notAppBundle,
      'The file is not an app bundle',
    );
  }
  final config = BundleConfig(ProtoMessage(archive.read(configPath)));
  if (!config.isApp) {
    throw const AabException(
      AabErrorCode.notAnApp,
      'The bundle is not for an app',
    );
  }
  if (!moduleFiles.containsKey('base')) {
    throw const AabException(
      AabErrorCode.notAppBundle,
      'The file is not an app bundle',
    );
  }
  moduleFiles.removeWhere((name, files) => !files.containsKey(_manifestPath));
  if (!moduleFiles.containsKey('base')) {
    throw const AabException(
      AabErrorCode.notAppBundle,
      'The file is not an app bundle',
    );
  }
  for (final files in moduleFiles.values) {
    final runtime = files['runtime_enabled_sdk_config.pb'];
    if (runtime != null && (archive.files[runtime]?.size ?? 0) > 0) {
      throw const AabException(
        AabErrorCode.needsRuntimeSdk,
        'The app needs SDKs that come separately, from Google Play',
      );
    }
  }
  final modules = <String, _Module>{};
  for (final entry in moduleFiles.entries) {
    final module = _Module(entry.key);
    module.files.addAll(entry.value);
    module.manifest = XmlElement.parse(
      ProtoMessage(archive.read(entry.value[_manifestPath]!)),
    );
    modules[entry.key] = module;
  }
  final base = modules['base']!;
  final minSdk =
      base.manifest
          .child('uses-sdk')
          ?.attributeById(_androidMinSdk)
          ?.intValue ??
      0;
  if (minSdk > device.sdk) {
    throw const AabException(
      AabErrorCode.sdkTooNew,
      'The app needs a newer version of Android',
    );
  }
  return _LoadedBundle(archive, config, metadata, modules, base);
}

bool _hasFeature(AabDeviceProfile device, String name, int version) =>
    device.hasFeature?.call(name, version) ?? true;

bool _comesWithTheApp(_Module module, AabDeviceProfile device) {
  final declaration = module.manifest.child('module');
  if (declaration == null) return true;
  module.isAssetPack = _assetPacks.contains(
    declaration.attribute('type')?.text,
  );
  final delivery = declaration.child('delivery');
  if (delivery == null) {
    return declaration.attribute('onDemand')?.isTrue != true;
  }
  final installTime = delivery.child('install-time');
  if (installTime == null) return false;
  final conditions =
      installTime.child('conditions')?.elements ?? const <XmlElement>[];
  return conditions.every((condition) {
    final value = condition.attribute('value')?.intValue;
    switch (condition.name) {
      case 'min-sdk':
        return value == null || device.sdk >= value;
      case 'max-sdk':
        return value == null || device.sdk <= value;
      case 'device-feature':
        final name = condition.attribute('name')?.text ?? '';
        return _hasFeature(
          device,
          name,
          condition.attribute('version')?.intValue ?? 0,
        );
      case 'device-groups':
        return false;
      default:
        return true;
    }
  });
}

String? _chooseAbi(List<_Module> installed, AabDeviceProfile device) {
  final withLibraries = installed
      .where((module) => module.abis.isNotEmpty)
      .toList();
  if (withLibraries.isEmpty) return null;
  String? best(Iterable<String> abis) {
    for (final abi in abis) {
      if (withLibraries.every((module) => module.abis.contains(abi))) {
        return abi;
      }
    }
    for (final abi in abis) {
      if (withLibraries.any((module) => module.abis.contains(abi))) return abi;
    }
    return null;
  }

  final needs32Bits = installed.any(
    (module) => module.files.keys.any((path) => path.endsWith('.bc')),
  );
  if (needs32Bits) {
    final chosen = best(device.abis.where((abi) => !abi.contains('64')));
    if (chosen != null) return chosen;
  }
  return best(device.abis) ??
      (throw const AabException(
        AabErrorCode.noAbiForDevice,
        'The app has no code for this device processor',
      ));
}

AabInspection inspectAabBundle(String path) {
  final archive = _Archive.open(path);
  try {
    const baseManifestName = 'base/manifest/AndroidManifest.xml';
    if (!archive.files.containsKey(baseManifestName)) {
      throw const AabException(
        AabErrorCode.notAppBundle,
        'The file is not an app bundle',
      );
    }
    final manifest = XmlElement.parse(
      ProtoMessage(archive.read(baseManifestName)),
    );
    final packageName = manifest.attribute('package')?.text ?? '';
    if (packageName.isEmpty) {
      throw const AabException(
        AabErrorCode.notAppBundle,
        'The app bundle has no package name',
      );
    }
    final versionCodeAttr = manifest.attributeById(_androidVersionCode);
    final versionNameAttr = manifest.attribute('versionName');
    final usesSdk = manifest.child('uses-sdk');
    final minSdk = usesSdk?.attributeById(_androidMinSdk)?.intValue;
    final targetSdk = usesSdk?.attributeById(_androidTargetSdk)?.intValue;

    final modules = <AabModuleSummary>[];
    final abis = <String>{};
    final folders = <String>{};
    for (final name in archive.files.keys) {
      final slash = name.indexOf('/');
      if (slash <= 0) continue;
      final folder = name.substring(0, slash);
      if (archive.files.containsKey('$folder/$_manifestPath')) {
        folders.add(folder);
      }
    }
    final ordered = [
      if (folders.contains('base')) 'base',
      ...[
        for (final name in folders)
          if (name != 'base') name,
      ]..sort(),
    ];
    for (final folder in ordered) {
      final moduleManifest = folder == 'base' && modules.isEmpty
          ? manifest
          : XmlElement.parse(
              ProtoMessage(archive.read('$folder/$_manifestPath')),
            );
      final declaration = moduleManifest.child('module');
      final isAssetPack = _assetPacks.contains(
        declaration?.attribute('type')?.text,
      );
      final moduleAbis = <String>{};
      final prefix = '$folder/lib/';
      for (final name in archive.files.keys) {
        if (!name.startsWith(prefix)) continue;
        final rest = name.substring(prefix.length);
        final slash = rest.indexOf('/');
        if (slash <= 0) continue;
        final abi = rest.substring(0, slash);
        moduleAbis.add(abi);
        abis.add(abi);
      }
      final moduleSdk = moduleManifest
          .child('uses-sdk')
          ?.attributeById(_androidMinSdk)
          ?.intValue;
      modules.add(
        AabModuleSummary(
          name: folder,
          isBase: folder == 'base',
          isAssetPack: isAssetPack,
          abis: moduleAbis.toList()..sort(),
          minSdk: moduleSdk,
        ),
      );
    }
    var sizeBytes = 0;
    try {
      sizeBytes = File(path).lengthSync();
    } catch (_) {}
    return AabInspection(
      path: path,
      fileName: aabBaseName(path),
      sizeBytes: sizeBytes,
      packageName: packageName,
      versionName: versionNameAttr?.type == ValueType.string
          ? versionNameAttr?.text
          : null,
      versionCode: versionCodeAttr?.intValue,
      minSdk: minSdk,
      targetSdk: targetSdk,
      modules: modules,
      abis: abis.toList(),
    );
  } finally {
    archive.close();
  }
}

class _Planned {
  final String path;
  final String archiveName;
  final bool forceStored;

  const _Planned(this.path, this.archiveName, {required this.forceStored});
}

AabConversionResult convertAabToApks({
  required String inputPath,
  required String outputDir,
  required AabDeviceProfile device,
  required AabSigningIdentity identity,
  AabProgressCallback? onProgress,
}) {
  onProgress?.call(AabStage.reading, null);
  final archive = _Archive.open(inputPath);
  try {
    final bundle = _loadBundle(archive, device);
    final base = bundle.base;
    final packageName = base.manifest.attribute('package')?.text ?? '';
    final others = bundle.modules.values
        .where((module) => module != base)
        .toList();
    final installed = [
      ...others.where((module) => _comesWithTheApp(module, device)),
      base,
    ];
    final abi = _chooseAbi(installed, device);
    final location = base.manifest
        .attributeById(_androidInstallLocation)
        ?.intValue;
    final isInternalOnly = location == null || (location != 0 && location != 2);
    final storesLibraries = bundle.config.storesNativeLibraries(
      device.sdk,
      isInternalOnly,
    );
    final signer = identity.signer;
    final languages = <String, List<String>>{};
    final outputs = <String, AabOutput>{};
    try {
      Directory(outputDir).createSync(recursive: true);
    } catch (error) {
      throw AabException(AabErrorCode.outputFailed, error.toString());
    }

    for (final module in installed) {
      final isBase = module == base;
      onProgress?.call(AabStage.converting, module.name);
      final planned = <String, _Planned>{};
      void plan(String path, String archiveName, bool forceStored) {
        planned[path] = _Planned(path, archiveName, forceStored: forceStored);
      }

      final assets = TargetedFolders(module.files.keys, bundle.config, device);
      final storesDex = bundle.config.storesDex(device.sdk);
      final storesAssets = module.isAssetPack && bundle.config.storesAssetPacks;
      module.files.forEach((path, archiveName) {
        final slash = path.indexOf('/');
        final top = slash < 0 ? path : path.substring(0, slash);
        final name = slash < 0 ? '' : path.substring(slash + 1);
        switch (top) {
          case 'dex':
            plan(name, archiveName, storesDex);
          case 'root':
            if (name != _manifestInApk && name != _tableInApk) {
              plan(name, archiveName, false);
            }
          case 'res':
            plan(path, archiveName, false);
          case 'lib':
            if (abi != null && path.startsWith('lib/$abi/')) {
              plan(path, archiveName, storesLibraries);
            }
          case 'assets':
            final inApk = assets.pathInApk(path);
            if (inApk != null) plan(inApk, archiveName, storesAssets);
        }
      });
      if (isBase) {
        for (final profile in const ['baseline.prof', 'baseline.profm']) {
          final archiveName =
              bundle
                  .metadata['BUNDLE-METADATA/com.android.tools.build.profiles/$profile'] ??
              bundle.metadata['BUNDLE-METADATA/assets.dexopt/$profile'];
          if (archiveName != null) {
            plan('assets/dexopt/$profile', archiveName, true);
          }
        }
      }

      final paths = planned.keys.toSet();
      var splitsIndex = 0;
      while (paths.contains('res/xml/splits$splitsIndex.xml')) {
        splitsIndex++;
      }
      final splitsName = 'splits$splitsIndex';
      final addsLocales =
          isBase &&
          bundle.config.addsLocaleConfig &&
          !paths.contains('res/xml/locales_config.xml') &&
          module.manifest
                  .child('application')
                  ?.attributeById(_androidLocaleConfig) ==
              null;

      final resourcesEntry = module.files['resources.pb'];
      ResourceTable? table;
      if (resourcesEntry != null) {
        table = ResourceTable(bundle.config.usesSparseResources(device.sdk));
        final added = isBase
            ? [splitsName, if (addsLocales) 'locales_config']
            : const <String>[];
        table.convert(
          ProtoMessage(archive.read(resourcesEntry)),
          addedXmlFiles: added,
        );
      }
      final localeSet = <String>{};
      for (final locale in table?.locales ?? const Iterable<String>.empty()) {
        localeSet.add(locale.split('-').first);
      }
      languages[isBase ? '' : module.name] = localeSet.toList()..sort();

      final manifest = _manifestFor(module, base, abi, storesLibraries);

      final addedIds = table?.addedIds ?? const <int>[];
      if (isBase && table != null && !table.isEmpty) {
        final application = manifest.childOrNew('application');
        final metaData = XmlElement('', 'meta-data');
        metaData
            .attributeOrNew('name', _androidName)
            .setText('com.android.vending.splits');
        metaData
            .attributeOrNew('resource', _androidResource)
            .setValue(ValueType.reference, addedIds[0]);
        application.children.add(metaData);
        if (addsLocales) {
          application
              .attributeOrNew('localeConfig', _androidLocaleConfig)
              .setValue(ValueType.reference, addedIds[1]);
        }
      }

      final apkPath = '$outputDir/${module.name}.apk';
      RandomAccessFile? file;
      try {
        file = File(apkPath).openSync(mode: FileMode.write);
        final writer = ApkWriter(file, signer);
        onProgress?.call(AabStage.signing, module.name);
        if (isBase && table != null && !table.isEmpty) {
          final splitsPath = 'res/xml/$splitsName.xml';
          final bytes = BinaryXml.encode(_languageList(languages));
          writer.add(
            splitsPath,
            bytes,
            forceStored: bundle.config.storesPath(splitsPath),
          );
          if (addsLocales) {
            const localesPath = 'res/xml/locales_config.xml';
            final localeBytes = BinaryXml.encode(_localeConfig(table.locales));
            writer.add(
              localesPath,
              localeBytes,
              forceStored: bundle.config.storesPath(localesPath),
            );
          }
        }
        writer.add(_manifestInApk, BinaryXml.encode(manifest, utf16: true));
        if (table != null && !table.isEmpty) {
          writer.add(_tableInApk, table.file.toBytes(), forceStored: true);
        }
        final protoXml = table?.protoXmlFiles ?? const <String>{};
        for (final item in planned.values) {
          final raw = archive.read(item.archiveName);
          final Uint8List bytes;
          if (protoXml.contains(item.path)) {
            bytes = BinaryXml.encode(XmlElement.parse(ProtoMessage(raw)));
          } else {
            bytes = raw;
          }
          final alignment = item.path.endsWith('.so')
              ? bundle.config.nativeLibraryAlignment
              : 4;
          writer.add(
            item.path,
            bytes,
            forceStored:
                item.forceStored || bundle.config.storesPath(item.path),
            alignment: alignment,
          );
        }
        writer.finish();
      } on AabException {
        rethrow;
      } on FileSystemException catch (error) {
        throw AabException(AabErrorCode.outputFailed, error.toString());
      } catch (error) {
        throw AabException(AabErrorCode.outputFailed, error.toString());
      } finally {
        try {
          file?.closeSync();
        } catch (_) {}
      }
      outputs[module.name] = AabOutput(
        path: apkPath,
        moduleName: module.name,
        sizeBytes: File(apkPath).lengthSync(),
        isBase: isBase,
      );
    }

    final ordered = <AabOutput>[
      outputs['base']!,
      ...installed
          .where((module) => module != base)
          .map((module) => outputs[module.name]!),
    ];
    onProgress?.call(AabStage.completed, null);
    return AabConversionResult(outputs: ordered, packageName: packageName);
  } finally {
    archive.close();
  }
}

XmlElement _manifestFor(
  _Module module,
  _Module base,
  String? abi,
  bool storesLibraries,
) {
  final manifest = module.manifest;
  manifest.attributes.removeWhere((a) => a.name == 'configForSplit');
  if (module == base) {
    manifest.attributes.removeWhere(
      (a) => (a.name == 'split' && a.id == 0) || a.id == _androidIsFeatureSplit,
    );
  } else {
    manifest.attributeOrNew('split').setText(module.name);
    manifest
        .attributeOrNew('isFeatureSplit', _androidIsFeatureSplit)
        .setBool(true);
    final basePackage = base.manifest.attribute('package');
    if (basePackage != null) {
      manifest.attributeOrNew('package').setFrom(basePackage);
    }
    final versionCode = base.manifest.attributeById(_androidVersionCode);
    if (versionCode != null) {
      manifest
          .attributeOrNew('versionCode', _androidVersionCode)
          .setFrom(versionCode);
    }
    final versionMajor = base.manifest.attributeById(_androidVersionCodeMajor);
    if (versionMajor != null) {
      manifest
          .attributeOrNew('versionCodeMajor', _androidVersionCodeMajor)
          .setFrom(versionMajor);
    }
  }
  final application = manifest.childOrNew('application');
  for (final component in application.elements) {
    component.attributes.removeWhere((a) => a.id == _androidSplitName);
  }
  if (abi != null && (module == base || module.abis.isNotEmpty)) {
    application
        .attributeOrNew('extractNativeLibs', _androidExtractNativeLibs)
        .setBool(!storesLibraries);
  }
  if (module.isAssetPack) {
    application.attributeOrNew('hasCode', _androidHasCode).setBool(false);
  }
  return manifest;
}

XmlElement _languageList(Map<String, List<String>> languages) {
  final root = XmlElement('', 'splits');
  languages.forEach((module, codes) {
    if (codes.isEmpty) return;
    final list = XmlElement('', 'language');
    for (final code in codes) {
      final item = XmlElement('', 'entry')
        ..attributeOrNew('key').setText(code)
        ..attributeOrNew('split').setText(module);
      list.children.add(item);
    }
    final moduleElement = XmlElement('', 'module')
      ..attributeOrNew('name').setText(module);
    moduleElement.children.add(list);
    root.children.add(moduleElement);
  });
  return root;
}

XmlElement _localeConfig(Iterable<String> locales) {
  final root = XmlElement('', 'locale-config');
  root.namespaces.add(const XmlNamespace('android', XmlElement.android, 0));
  for (final locale in locales) {
    root.children.add(
      XmlElement('', 'locale')
        ..attributeOrNew('name', _androidName).setText(locale),
    );
  }
  return root;
}
