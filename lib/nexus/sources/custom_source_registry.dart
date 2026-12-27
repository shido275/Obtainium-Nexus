import 'package:http/http.dart' as http;
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/nexus/sources/custom_source.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_safety.dart';

class CustomSourceRegistry {
  CustomSourceRegistry._();

  static final CustomSourceRegistry instance = CustomSourceRegistry._();

  static const String identifierPrefix = CustomSource.identifierPrefix;

  final List<CustomSource> _sources = [];
  http.Client Function()? _clientFactory;
  CustomSourceSafetyPolicy _policy = const CustomSourceSafetyPolicy();
  bool _allowPrivateHostsOverride = false;
  bool _includeInExports = false;

  List<CustomSource> get sources => List.unmodifiable(_sources);

  bool get includeInExports => _includeInExports;

  void setIncludeInExports(bool value) {
    _includeInExports = value;
  }

  bool get allowPrivateHostsOverride => _allowPrivateHostsOverride;

  void configure({
    http.Client Function()? clientFactory,
    CustomSourceSafetyPolicy policy = const CustomSourceSafetyPolicy(),
    bool allowPrivateHostsOverride = false,
  }) {
    _clientFactory = clientFactory;
    _policy = policy;
    _allowPrivateHostsOverride = allowPrivateHostsOverride;
    final definitions = _sources.map((source) => source.definition).toList();
    _sources.clear();
    for (final definition in definitions) {
      _sources.add(_build(definition));
    }
  }

  CustomSource _build(CustomSourceDefinition definition) => CustomSource(
    definition,
    client: _clientFactory?.call(),
    policy: _policy,
    allowPrivateHostsOverride: _allowPrivateHostsOverride,
  );

  void replaceAll(Iterable<CustomSourceDefinition> definitions) {
    _sources.clear();
    for (final definition in definitions) {
      _sources.add(_build(definition));
    }
  }

  void registerDefinition(CustomSourceDefinition definition) {
    _sources.removeWhere((source) => source.definition.id == definition.id);
    _sources.add(_build(definition));
  }

  void register(CustomSource source) {
    _sources.removeWhere(
      (existing) => existing.definition.id == source.definition.id,
    );
    _sources.add(source);
  }

  bool unregister(String id) {
    final before = _sources.length;
    _sources.removeWhere((source) => source.definition.id == id);
    return _sources.length != before;
  }

  void clear() {
    _sources.clear();
  }

  static String identifierFor(String id) => '$identifierPrefix$id';

  static bool isCustomSourceIdentifier(String? identifier) =>
      identifier != null && identifier.startsWith(identifierPrefix);

  CustomSource? byId(String id) {
    for (final source in _sources) {
      if (source.definition.id == id) return source;
    }
    return null;
  }

  CustomSource? byIdentifier(String identifier) {
    if (!isCustomSourceIdentifier(identifier)) return null;
    return byId(identifier.substring(identifierPrefix.length));
  }

  CustomSource? findForUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return null;
    for (final source in _sources) {
      if (source.matchesHost(uri.host)) return source;
    }
    for (final source in _sources) {
      try {
        source.sourceSpecificStandardizeURL(url, forSelection: true);
        return source;
      } on ObtainiumError {
        continue;
      }
    }
    return null;
  }
}
