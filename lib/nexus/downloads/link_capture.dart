import 'package:obtainium/nexus/downloads/download_models.dart';

const _deepLinkSchemes = ['obtainiumnexus', 'obtainium'];

bool isSupportedDownloadScheme(String scheme) {
  final lower = scheme.toLowerCase();
  return lower == 'http' || lower == 'https';
}

Uri parseDownloadAddress(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    throw const FormatException('Download URL is empty');
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null) {
    throw FormatException('Invalid download URL: $raw');
  }
  if (!isSupportedDownloadScheme(uri.scheme)) {
    throw FormatException('Unsupported download URL scheme: ${uri.scheme}');
  }
  if (uri.host.isEmpty) {
    throw FormatException('Download URL has no host: $raw');
  }
  return uri;
}

bool isDownloadDeepLink(Uri uri) {
  if (!_deepLinkSchemes.contains(uri.scheme.toLowerCase())) return false;
  if (uri.host.toLowerCase() == 'download') return true;
  final path = uri.path.toLowerCase();
  return path == '/download' || path == 'download';
}

enum CaptureSource { deepLink, clipboard, dragDrop, batchList, manual }

class CapturedDownloadLink {
  const CapturedDownloadLink({
    required this.uri,
    required this.source,
    this.fileName,
  });

  final Uri uri;
  final CaptureSource source;
  final String? fileName;

  String get url => uri.toString();

  DownloadRequest toRequest({
    String? destinationDirectory,
    String? fileName,
    DownloadPriority priority = DownloadPriority.normal,
    Map<String, String> headers = const {},
    String? sha256,
    int? maxSegments,
    int? maxRetries,
    int? speedLimitBytesPerSecond,
    bool overwriteExisting = false,
    String? proxy,
  }) {
    return DownloadRequest(
      url: url,
      fileName: fileName ?? this.fileName,
      headers: headers,
      sha256: sha256,
      priority: priority,
      maxSegments: maxSegments,
      maxRetries: maxRetries,
      speedLimitBytesPerSecond: speedLimitBytesPerSecond,
      overwriteExisting: overwriteExisting,
      proxy: proxy,
      destinationDirectory: destinationDirectory,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is CapturedDownloadLink &&
      other.uri == uri &&
      other.source == source &&
      other.fileName == fileName;

  @override
  int get hashCode => Object.hash(uri, source, fileName);

  @override
  String toString() => 'CapturedDownloadLink($url, ${source.name})';
}

class DownloadLinkCapture {
  DownloadLinkCapture._();

  static const deepLinkScheme = 'obtainiumnexus';

  static final RegExp _httpPattern = RegExp(
    r'''https?://[^\s<>"']+''',
    caseSensitive: false,
  );

  static final RegExp _deepLinkPattern = RegExp(
    r'''obtainium(?:nexus)?://download\?[^\s<>"']+''',
    caseSensitive: false,
  );

  static List<CapturedDownloadLink> parseDeepLink(Uri uri) {
    if (!isDownloadDeepLink(uri)) return const [];
    final values = <String>[
      ...uri.queryParametersAll['url'] ?? const <String>[],
    ];
    if (values.isEmpty) {
      throw const FormatException('Download link has no url parameter');
    }
    final links = <CapturedDownloadLink>[];
    for (final value in values) {
      final parsed = parseDownloadAddress(value);
      links.add(
        CapturedDownloadLink(
          uri: parsed,
          source: CaptureSource.deepLink,
          fileName: _fileNameHint(uri.queryParameters['fileName']),
        ),
      );
    }
    return links;
  }

  static String? _fileNameHint(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static List<CapturedDownloadLink> parseClipboardText(
    String? text, {
    CaptureSource source = CaptureSource.clipboard,
  }) {
    if (text == null || text.trim().isEmpty) return const [];
    final links = <CapturedDownloadLink>[];
    final seen = <String>{};
    void add(CapturedDownloadLink link) {
      if (seen.add(link.url)) links.add(link);
    }

    for (final token in text.trim().split(RegExp(r'\s+'))) {
      final cleaned = _stripToken(token, source);
      if (cleaned.isEmpty) continue;
      final parsed = Uri.tryParse(cleaned);
      if (parsed == null || !parsed.hasScheme) continue;
      if (isDownloadDeepLink(parsed)) {
        try {
          for (final link in parseDeepLink(parsed)) {
            add(
              CapturedDownloadLink(
                uri: link.uri,
                source: source,
                fileName: link.fileName,
              ),
            );
          }
        } on FormatException {
          continue;
        }
        continue;
      }
      if (isSupportedDownloadScheme(parsed.scheme) && parsed.host.isNotEmpty) {
        add(CapturedDownloadLink(uri: parsed, source: source));
      }
    }

    if (links.isEmpty) {
      final deepMatches = _deepLinkPattern.allMatches(text);
      var stripped = text;
      for (final match in deepMatches) {
        final raw = _stripToken(match.group(0)!, source);
        final parsed = Uri.tryParse(raw);
        if (parsed != null && isDownloadDeepLink(parsed)) {
          try {
            for (final link in parseDeepLink(parsed)) {
              add(
                CapturedDownloadLink(
                  uri: link.uri,
                  source: source,
                  fileName: link.fileName,
                ),
              );
            }
          } on FormatException {
            continue;
          }
        }
        stripped = stripped.replaceFirst(match.group(0)!, ' ');
      }
      for (final match in _httpPattern.allMatches(stripped)) {
        final raw = _stripToken(match.group(0)!, source);
        final parsed = Uri.tryParse(raw);
        if (parsed != null &&
            isSupportedDownloadScheme(parsed.scheme) &&
            parsed.host.isNotEmpty) {
          add(CapturedDownloadLink(uri: parsed, source: source));
        }
      }
    }
    return links;
  }

  static List<CapturedDownloadLink> parseDroppedText(String text) =>
      parseClipboardText(text, source: CaptureSource.dragDrop);

  static List<CapturedDownloadLink> parseTextInput(String text) =>
      parseClipboardText(text, source: CaptureSource.manual);

  static List<CapturedDownloadLink> parseBatchUrlList(
    String text, {
    bool dedupe = true,
  }) {
    final links = <CapturedDownloadLink>[];
    final seen = <String>{};
    final lines = text.split(RegExp(r'\r\n|\r|\n'));
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parsed = Uri.tryParse(line);
      if (parsed == null) {
        throw FormatException('Invalid URL on line ${i + 1}: $line');
      }
      if (isDownloadDeepLink(parsed)) {
        List<CapturedDownloadLink> deepLinks;
        try {
          deepLinks = parseDeepLink(parsed);
        } on FormatException catch (e) {
          throw FormatException('Invalid link on line ${i + 1}: ${e.message}');
        }
        for (final link in deepLinks) {
          if (!dedupe || seen.add(link.url)) {
            links.add(
              CapturedDownloadLink(
                uri: link.uri,
                source: CaptureSource.batchList,
                fileName: link.fileName,
              ),
            );
          }
        }
        continue;
      }
      if (!isSupportedDownloadScheme(parsed.scheme) || parsed.host.isEmpty) {
        throw FormatException('Unsupported URL on line ${i + 1}: $line');
      }
      if (!dedupe || seen.add(parsed.toString())) {
        links.add(
          CapturedDownloadLink(uri: parsed, source: CaptureSource.batchList),
        );
      }
    }
    return links;
  }

  static String _stripToken(String token, CaptureSource source) {
    var value = token.trim();
    value = value.replaceAll(RegExp(r'''^[("'\[<{]+'''), '');
    value = value.replaceAll(RegExp(r'''[)"'\]>}.,;:!?]+$'''), '');
    return value;
  }
}

class ClipboardWatcher {
  ClipboardWatcher({required this.readClipboard});

  final Future<String?> Function() readClipboard;
  final Set<String> _seen = <String>{};

  Set<String> get seenUrls => Set.unmodifiable(_seen);

  List<CapturedDownloadLink> capture(
    String? text, {
    CaptureSource source = CaptureSource.clipboard,
  }) {
    final found = DownloadLinkCapture.parseClipboardText(text, source: source);
    final fresh = <CapturedDownloadLink>[];
    for (final link in found) {
      if (_seen.add(link.url)) fresh.add(link);
    }
    return fresh;
  }

  Future<List<CapturedDownloadLink>> poll() async {
    final text = await readClipboard();
    return capture(text);
  }

  void reset() => _seen.clear();
}
