import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/models/app.dart';

enum IpaHandoffKind {
  saveFile,
  shareSheet,
  sideStore,
  altStore,
  altStoreClassic,
  feather,
  trollStore,
  copyUrl,
  copyPath,
  markInstalled,
}

class IpaHandoffOption {
  final IpaHandoffKind kind;
  final String labelKey;
  final String? uri;
  final String? value;
  final bool requiresRemoteUrl;
  final bool requiresLocalFile;

  const IpaHandoffOption({
    required this.kind,
    required this.labelKey,
    this.uri,
    this.value,
    this.requiresRemoteUrl = false,
    this.requiresLocalFile = false,
  });
}

class IpaHandoffException implements Exception {
  final String message;

  const IpaHandoffException(this.message);

  @override
  String toString() => 'IpaHandoffException: $message';
}

class IpaHandoffPlanner {
  static String? validateHostedIpaUrl(String? url) {
    if (url == null) return null;
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    return uri.toString();
  }

  static String _requireHostedIpaUrl(String url) {
    final validated = validateHostedIpaUrl(url);
    if (validated == null) {
      throw const IpaHandoffException(
        'The IPA must be hosted at an https URL for this hand-off',
      );
    }
    return validated;
  }

  static String _installQueryUrl(String scheme, String ipaUrl) {
    final validated = _requireHostedIpaUrl(ipaUrl);
    return Uri(
      scheme: scheme,
      host: 'install',
      queryParameters: {'url': validated},
    ).toString();
  }

  static String sideStoreInstallUrl(String ipaUrl) =>
      _installQueryUrl('sidestore', ipaUrl);

  static String altStoreInstallUrl(String ipaUrl) =>
      _installQueryUrl('altstore', ipaUrl);

  static String altStoreClassicInstallUrl(String ipaUrl) =>
      _installQueryUrl('altstore-classic', ipaUrl);

  static String featherInstallUrl(String ipaUrl) =>
      'feather://install/${_requireHostedIpaUrl(ipaUrl)}';

  static String trollStoreInstallUrl(String ipaUrl) =>
      _installQueryUrl('apple-magnifier', ipaUrl);

  static String featherSourceUrl(String repoUrl) {
    final validated = _requireHostedIpaUrl(repoUrl);
    return 'feather://source/$validated';
  }

  static List<IpaHandoffOption> buildOptions({
    String? localPath,
    String? remoteUrl,
    bool sideStoreInstalled = false,
    bool altStoreInstalled = false,
    bool featherInstalled = false,
    bool trollStorePresent = false,
  }) {
    final hosted = validateHostedIpaUrl(remoteUrl);
    final trimmedLocal = localPath?.trim() ?? '';
    final hasLocal = trimmedLocal.isNotEmpty;
    final options = <IpaHandoffOption>[];
    if (hasLocal) {
      options.add(
        IpaHandoffOption(
          kind: IpaHandoffKind.saveFile,
          labelKey: 'ipaSaveToFiles',
          value: trimmedLocal,
          requiresLocalFile: true,
        ),
      );
      options.add(
        IpaHandoffOption(
          kind: IpaHandoffKind.shareSheet,
          labelKey: 'share',
          value: trimmedLocal,
          requiresLocalFile: true,
        ),
      );
      options.add(
        IpaHandoffOption(
          kind: IpaHandoffKind.copyPath,
          labelKey: 'ipaCopyPath',
          value: trimmedLocal,
          requiresLocalFile: true,
        ),
      );
    }
    if (hosted != null) {
      if (sideStoreInstalled) {
        options.add(
          IpaHandoffOption(
            kind: IpaHandoffKind.sideStore,
            labelKey: 'ipaOpenInSideStore',
            uri: sideStoreInstallUrl(hosted),
            value: hosted,
            requiresRemoteUrl: true,
          ),
        );
      }
      if (altStoreInstalled) {
        options.add(
          IpaHandoffOption(
            kind: IpaHandoffKind.altStore,
            labelKey: 'ipaOpenInAltStore',
            uri: altStoreInstallUrl(hosted),
            value: hosted,
            requiresRemoteUrl: true,
          ),
        );
        options.add(
          IpaHandoffOption(
            kind: IpaHandoffKind.altStoreClassic,
            labelKey: 'ipaOpenInAltStoreClassic',
            uri: altStoreClassicInstallUrl(hosted),
            value: hosted,
            requiresRemoteUrl: true,
          ),
        );
      }
      if (featherInstalled) {
        options.add(
          IpaHandoffOption(
            kind: IpaHandoffKind.feather,
            labelKey: 'ipaOpenInFeather',
            uri: featherInstallUrl(hosted),
            value: hosted,
            requiresRemoteUrl: true,
          ),
        );
      }
      if (trollStorePresent) {
        options.add(
          IpaHandoffOption(
            kind: IpaHandoffKind.trollStore,
            labelKey: 'ipaInstallWithTrollStore',
            uri: trollStoreInstallUrl(hosted),
            value: hosted,
            requiresRemoteUrl: true,
          ),
        );
      }
      options.add(
        IpaHandoffOption(
          kind: IpaHandoffKind.copyUrl,
          labelKey: 'ipaCopyUrl',
          value: hosted,
          requiresRemoteUrl: true,
        ),
      );
    }
    options.add(
      const IpaHandoffOption(
        kind: IpaHandoffKind.markInstalled,
        labelKey: 'ipaMarkInstalled',
      ),
    );
    return options;
  }

  static App markInstalledVersion(App app, {required String version}) {
    final trimmed = version.trim();
    if (trimmed.isEmpty) {
      throw const IpaHandoffException('Installed version cannot be empty');
    }
    return app.copyWith(installedVersion: trimmed);
  }
}

abstract class TrollStoreDetector {
  Future<bool> isTrollStoreAvailable();
}

class SchemeTrollStoreDetector implements TrollStoreDetector {
  SchemeTrollStoreDetector(this.canOpenUrl);

  final Future<bool> Function(String url) canOpenUrl;

  static const String detectionUrl = 'apple-magnifier://';

  @override
  Future<bool> isTrollStoreAvailable() async {
    try {
      return await canOpenUrl(detectionUrl);
    } catch (e) {
      AppLogger.debug('TrollStore detection failed: $e');
      return false;
    }
  }
}
