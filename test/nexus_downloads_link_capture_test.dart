import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/downloads/download_models.dart';
import 'package:obtainium/nexus/downloads/link_capture.dart';

void main() {
  group('DownloadLinkCapture', () {
    test('parses obtainiumnexus download deep links', () {
      final uri = Uri.parse(
        'obtainiumnexus://download?url=https%3A%2F%2Fexample.com%2Ffiles%2Fapp.zip&fileName=my-app.zip',
      );
      expect(isDownloadDeepLink(uri), isTrue);
      final links = DownloadLinkCapture.parseDeepLink(uri);
      expect(links, hasLength(1));
      expect(links.single.url, 'https://example.com/files/app.zip');
      expect(links.single.fileName, 'my-app.zip');
      expect(links.single.source, CaptureSource.deepLink);
      expect(links.single.uri.scheme, 'https');
    });

    test('parses legacy scheme and path form with multiple urls', () {
      final pathForm = Uri.parse(
        'obtainium:///download?url=https%3A%2F%2Fa.example%2Fone.apk&url=https%3A%2F%2Fb.example%2Ftwo.apk',
      );
      final links = DownloadLinkCapture.parseDeepLink(pathForm);
      expect(links.map((l) => l.url), [
        'https://a.example/one.apk',
        'https://b.example/two.apk',
      ]);
      expect(
        DownloadLinkCapture.parseDeepLink(Uri.parse('https://x/y')),
        isEmpty,
      );
    });

    test('rejects deep links without a safe http url', () {
      expect(
        () => DownloadLinkCapture.parseDeepLink(
          Uri.parse('obtainiumnexus://download'),
        ),
        throwsFormatException,
      );
      expect(
        () => DownloadLinkCapture.parseDeepLink(
          Uri.parse(
            'obtainiumnexus://download?url=file%3A%2F%2F%2Fetc%2Fpasswd',
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => DownloadLinkCapture.parseDeepLink(
          Uri.parse('obtainiumnexus://download?url=javascript%3Aalert(1)'),
        ),
        throwsFormatException,
      );
    });

    test('captures urls from clipboard prose and keeps order without dups', () {
      const text =
          'Grab it here: https://example.com/a.zip. Backup: http://mirror.example/b.zip, and again https://example.com/a.zip';
      final links = DownloadLinkCapture.parseClipboardText(text);
      expect(links.map((l) => l.url), [
        'https://example.com/a.zip',
        'http://mirror.example/b.zip',
      ]);
      expect(links.every((l) => l.source == CaptureSource.clipboard), isTrue);
    });

    test('captures deep links from clipboard and dropped text', () {
      const text =
          'obtainiumnexus://download?url=https%3A%2F%2Fexample.com%2Fdrop.deb';
      final clipboard = DownloadLinkCapture.parseClipboardText(text);
      expect(clipboard, hasLength(1));
      expect(clipboard.single.url, 'https://example.com/drop.deb');
      final dropped = DownloadLinkCapture.parseDroppedText(text);
      expect(dropped.single.source, CaptureSource.dragDrop);
      expect(DownloadLinkCapture.parseDroppedText('not a link'), isEmpty);
      expect(DownloadLinkCapture.parseClipboardText(null), isEmpty);
    });

    test('converts captured links into download requests', () {
      final captured = DownloadLinkCapture.parseDroppedText(
        'https://example.com/file%20name.iso',
      ).single;
      final request = captured.toRequest(
        destinationDirectory: '/tmp/downloads',
        priority: DownloadPriority.high,
        speedLimitBytesPerSecond: 1024,
        sha256: 'a' * 64,
      );
      expect(request.url, 'https://example.com/file%20name.iso');
      expect(request.destinationDirectory, '/tmp/downloads');
      expect(request.priority, DownloadPriority.high);
      expect(request.speedLimitBytesPerSecond, 1024);
      expect(request.sha256, 'a' * 64);
    });

    test('parses batch url lists and rejects bad lines', () {
      const list = '''
# comment
https://example.com/one.zip
  https://example.com/two.zip  

obtainiumnexus://download?url=https%3A%2F%2Fexample.com%2Fthree.zip
https://example.com/one.zip
''';
      final links = DownloadLinkCapture.parseBatchUrlList(list);
      expect(links.map((l) => l.url), [
        'https://example.com/one.zip',
        'https://example.com/two.zip',
        'https://example.com/three.zip',
      ]);
      expect(links.every((l) => l.source == CaptureSource.batchList), isTrue);
      expect(
        DownloadLinkCapture.parseBatchUrlList(list, dedupe: false),
        hasLength(4),
      );
      expect(
        () => DownloadLinkCapture.parseBatchUrlList(
          'https://ok.example/a.zip\nftp://bad.example/b.zip',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('line 2'),
          ),
        ),
      );
      expect(
        DownloadLinkCapture.parseBatchUrlList('  \n# only comments'),
        isEmpty,
      );
    });

    test('clipboard watcher reports each url only once', () async {
      var clipboard = 'https://example.com/new.zip';
      final watcher = ClipboardWatcher(readClipboard: () async => clipboard);
      final first = await watcher.poll();
      expect(first.map((l) => l.url), ['https://example.com/new.zip']);
      final second = await watcher.poll();
      expect(second, isEmpty);
      clipboard = 'https://example.com/other.zip';
      final third = await watcher.poll();
      expect(third.map((l) => l.url), ['https://example.com/other.zip']);
      watcher.reset();
      final fourth = await watcher.poll();
      expect(fourth, hasLength(1));
    });

    test('validates single addresses and schemes', () {
      expect(
        parseDownloadAddress(' https://example.com/a.zip ').toString(),
        'https://example.com/a.zip',
      );
      expect(parseDownloadAddress('http://example.com').scheme, 'http');
      expect(() => parseDownloadAddress(''), throwsFormatException);
      expect(
        () => parseDownloadAddress('ftp://example.com/a'),
        throwsFormatException,
      );
      expect(
        () => parseDownloadAddress('https:///nohost'),
        throwsFormatException,
      );
      expect(isSupportedDownloadScheme('HTTPS'), isTrue);
      expect(isSupportedDownloadScheme('data'), isFalse);
    });
  });
}
