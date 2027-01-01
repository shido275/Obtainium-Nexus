import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/virus_total_client.dart';
import 'package:obtainium/nexus/safety/virus_total_exceptions.dart';
import 'package:obtainium/nexus/safety/virus_total_rate_limiter.dart';

class _RecordedRequest {
  final String method;
  final String path;
  final Map<String, String> headers;
  final List<int> body;

  _RecordedRequest(this.method, this.path, this.headers, this.body);
}

Future<void> _json(
  HttpResponse response,
  Object payload, {
  int status = 200,
  Map<String, String>? headers,
}) async {
  response.statusCode = status;
  response.headers.contentType = ContentType.json;
  headers?.forEach(response.headers.set);
  response.write(jsonEncode(payload));
  await response.close();
}

void main() {
  group('VirusTotalRateLimiter', () {
    test('enforces the per-minute limit and recovers after a minute', () {
      var now = DateTime.utc(2026, 12, 26, 12);
      final limiter = VirusTotalRateLimiter(now: () => now);
      for (var i = 0; i < 4; i++) {
        limiter.consume();
        now = now.add(const Duration(seconds: 1));
      }
      expect(limiter.remainingThisMinute, 0);
      expect(
        () => limiter.consume(),
        throwsA(
          isA<VtRateLimitException>()
              .having((e) => e.dailyLimit, 'dailyLimit', isFalse)
              .having(
                (e) => e.retryAfter,
                'retryAfter',
                const Duration(seconds: 56),
              ),
        ),
      );
      now = now.add(const Duration(seconds: 61));
      limiter.consume();
      expect(limiter.remainingThisMinute, 3);
    });

    test('enforces the daily limit and reports the reset delay', () {
      var now = DateTime.utc(2026, 12, 26, 12);
      final limiter = VirusTotalRateLimiter(
        now: () => now,
        perMinute: 10,
        perDay: 2,
      );
      limiter.consume();
      limiter.consume();
      expect(limiter.remainingToday, 0);
      expect(
        () => limiter.consume(),
        throwsA(
          isA<VtRateLimitException>()
              .having((e) => e.dailyLimit, 'dailyLimit', isTrue)
              .having(
                (e) => e.retryAfter,
                'retryAfter',
                const Duration(hours: 12),
              ),
        ),
      );
      now = DateTime.utc(2026, 12, 27, 0, 0, 1);
      expect(limiter.remainingToday, 2);
      limiter.consume();
    });
  });

  group('VirusTotalClient', () {
    late HttpServer server;
    late List<_RecordedRequest> requests;
    late Future<void> Function(HttpRequest request, List<int> body) handler;
    late String base;

    setUp(() async {
      requests = [];
      handler = (request, body) async {
        request.response.statusCode = 404;
        await request.response.close();
      };
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}/api/v3';
      server.listen((request) async {
        final body = <int>[];
        await for (final chunk in request) {
          body.addAll(chunk);
        }
        final headers = <String, String>{};
        request.headers.forEach((name, values) {
          headers[name.toLowerCase()] = values.join(',');
        });
        requests.add(
          _RecordedRequest(
            request.method,
            request.uri.toString(),
            headers,
            body,
          ),
        );
        await handler(request, body);
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    VirusTotalClient client({
      String apiKey = 'test-secret-key',
      int smallLimit = vtPublicApiSmallUploadMaxBytes,
      int largeLimit = vtPublicApiLargeUploadMaxBytes,
      VirusTotalRateLimiter? limiter,
    }) {
      return VirusTotalClient(
        apiKey: apiKey,
        baseUrl: base,
        smallUploadLimitBytes: smallLimit,
        largeUploadLimitBytes: largeLimit,
        rateLimiter: limiter,
        timeout: const Duration(seconds: 5),
      );
    }

    test('rejects an empty key and malformed hashes', () {
      expect(() => client(apiKey: '   '), throwsArgumentError);
      expect(() => client().lookupFileHash('not-a-hash'), throwsArgumentError);
    });

    test('looks up a file hash and parses the report', () async {
      final sha = 'a' * 64;
      handler = (request, body) async {
        expect(request.uri.path, '/api/v3/files/$sha');
        await _json(request.response, {
          'data': {
            'attributes': {
              'meaningful_name': 'tool.exe',
              'last_analysis_date': 1766707200,
              'permalink': 'https://www.virustotal.com/gui/file/$sha',
              'last_analysis_stats': {
                'malicious': 0,
                'suspicious': 0,
                'undetected': 60,
                'harmless': 5,
                'timeout': 0,
                'failure': 0,
              },
            },
          },
        });
      };
      final report = await client().lookupFileHash(sha.toUpperCase());
      expect(report.known, isTrue);
      expect(report.clean, isTrue);
      expect(report.sha256, sha);
      expect(report.meaningfulName, 'tool.exe');
      expect(report.stats.total, 65);
      expect(report.permalink, contains(sha));
      expect(report.lastAnalysisDate, isNotNull);
      expect(requests.single.headers['x-apikey'], 'test-secret-key');
    });

    test('unknown hash returns known=false and never auto-uploads', () async {
      final sha = 'b' * 64;
      final report = await client().lookupFileHash(sha);
      expect(report.known, isFalse);
      expect(report.stats, same(VtAnalysisStats.empty));
      expect(requests.length, 1);
      expect(requests.single.method, 'GET');
      expect(requests.where((r) => r.method == 'POST'), isEmpty);
      expect(requests.single.headers['x-apikey'], 'test-secret-key');
    });

    test('looks up URLs with base64url ids and domains', () async {
      const url = 'https://example.com/download?a=1';
      final expectedId = base64Url.encode(utf8.encode(url)).replaceAll('=', '');
      handler = (request, body) async {
        if (request.uri.path == '/api/v3/urls/$expectedId') {
          await _json(request.response, {
            'data': {
              'attributes': {
                'last_analysis_stats': {'malicious': 2, 'suspicious': 1},
                'permalink': 'https://www.virustotal.com/gui/url/test',
              },
            },
          });
          return;
        }
        if (request.uri.path == '/api/v3/domains/example.com') {
          await _json(request.response, {
            'data': {
              'attributes': {
                'last_analysis_stats': {'malicious': 0, 'suspicious': 1},
              },
            },
          });
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      };
      final vt = client();
      final urlReport = await vt.lookupUrl(url);
      expect(urlReport.known, isTrue);
      expect(urlReport.url, url);
      expect(urlReport.stats.malicious, 2);
      expect(urlReport.stats.suspicious, 1);
      final domainReport = await vt.lookupDomain('Example.COM');
      expect(domainReport.known, isTrue);
      expect(domainReport.domain, 'example.com');
      expect(domainReport.stats.suspicious, 1);
    });

    test('maps auth, rate limit and API errors', () async {
      final sha = 'c' * 64;
      handler = (request, body) async {
        await _json(request.response, {
          'error': {'message': 'Wrong API key'},
        }, status: 401);
      };
      await expectLater(
        client().lookupFileHash(sha),
        throwsA(
          isA<VtAuthException>()
              .having((e) => e.statusCode, 'statusCode', 401)
              .having((e) => e.message, 'message', 'Wrong API key')
              .having(
                (e) => e.toString(),
                'text',
                isNot(contains('test-secret-key')),
              ),
        ),
      );

      handler = (request, body) async {
        await _json(
          request.response,
          {
            'error': {'message': 'Too many requests'},
          },
          status: 429,
          headers: {'retry-after': '7'},
        );
      };
      await expectLater(
        client().lookupFileHash(sha),
        throwsA(
          isA<VtRateLimitException>().having(
            (e) => e.retryAfter,
            'retryAfter',
            const Duration(seconds: 7),
          ),
        ),
      );

      handler = (request, body) async {
        await _json(request.response, {
          'error': {'message': 'boom'},
        }, status: 500);
      };
      await expectLater(
        client().lookupFileHash(sha),
        throwsA(
          isA<VtApiException>()
              .having((e) => e.statusCode, 'statusCode', 500)
              .having((e) => e.message, 'message', 'boom'),
        ),
      );

      handler = (request, body) async {
        request.response.statusCode = 200;
        request.response.write('not json');
        await request.response.close();
      };
      await expectLater(
        client().lookupFileHash(sha),
        throwsA(isA<VtApiException>()),
      );
    });

    test(
      'local rate limiter blocks requests before they reach the server',
      () async {
        handler = (request, body) async {
          await _json(request.response, {
            'data': {
              'attributes': {
                'last_analysis_stats': {'undetected': 5},
              },
            },
          });
        };
        var now = DateTime.utc(2026, 12, 26, 12);
        final limiter = VirusTotalRateLimiter(now: () => now, perMinute: 1);
        final vt = client(limiter: limiter);
        await vt.lookupFileHash('d' * 64);
        expect(requests.length, 1);
        await expectLater(
          vt.lookupFileHash('e' * 64),
          throwsA(isA<VtRateLimitException>()),
        );
        expect(requests.length, 1);
        now = now.add(const Duration(minutes: 1, seconds: 1));
        await vt.lookupFileHash('e' * 64);
        expect(requests.length, 2);
      },
    );

    test('uploads small files only when explicitly called', () async {
      final tempDir = await Directory.systemTemp.createTemp('nexus_safety_vt_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final file = File('${tempDir.path}${Platform.pathSeparator}sample.bin');
      final content = utf8.encode('small-sample-content');
      await file.writeAsBytes(content);
      handler = (request, body) async {
        if (request.method == 'POST' && request.uri.path == '/api/v3/files') {
          expect(request.headers.value('x-apikey'), 'test-secret-key');
          expect(request.headers.contentType?.mimeType, 'multipart/form-data');
          expect(
            utf8.decode(body, allowMalformed: true),
            contains('small-sample-content'),
          );
          await _json(request.response, {
            'data': {'type': 'analysis', 'id': 'analysis-small'},
          });
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      };
      final result = await client().uploadFile(file);
      expect(result.analysisId, 'analysis-small');
      expect(result.usedLargeUpload, isFalse);
      expect(result.sizeBytes, content.length);
      expect(result.sha256, sha256.convert(content).toString());
      expect(requests.length, 1);
      expect(requests.single.method, 'POST');
    });

    test('uses the large-file upload URL flow for bigger files', () async {
      final tempDir = await Directory.systemTemp.createTemp('nexus_safety_vt_');
      addTearDown(() async {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });
      final file = File('${tempDir.path}${Platform.pathSeparator}big.bin');
      final content = utf8.encode('0123456789abcdefghij');
      await file.writeAsBytes(content);
      handler = (request, body) async {
        if (request.method == 'GET' &&
            request.uri.path == '/api/v3/files/upload_url') {
          await _json(request.response, {'data': '$base/upload-target'});
          return;
        }
        if (request.method == 'POST' &&
            request.uri.path == '/api/v3/upload-target') {
          expect(
            utf8.decode(body, allowMalformed: true),
            contains('0123456789'),
          );
          await _json(request.response, {
            'data': {'type': 'analysis', 'id': 'analysis-large'},
          });
          return;
        }
        request.response.statusCode = 404;
        await request.response.close();
      };
      final result = await client(
        smallLimit: 5,
        largeLimit: 50,
      ).uploadFile(file);
      expect(result.analysisId, 'analysis-large');
      expect(result.usedLargeUpload, isTrue);
      expect(result.sha256, sha256.convert(content).toString());
      expect(requests.map((r) => r.method).toList(), ['GET', 'POST']);
      expect(requests.last.path, '/api/v3/upload-target');
      expect(requests.last.headers.containsKey('x-apikey'), isFalse);
    });

    test(
      'rejects unexpected upload hosts and oversized or empty files',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'nexus_safety_vt_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) await tempDir.delete(recursive: true);
        });
        final file = File('${tempDir.path}${Platform.pathSeparator}file.bin');
        await file.writeAsBytes(utf8.encode('0123456789'));
        handler = (request, body) async {
          if (request.uri.path == '/api/v3/files/upload_url') {
            await _json(request.response, {
              'data': 'https://evil.example/upload',
            });
            return;
          }
          request.response.statusCode = 404;
          await request.response.close();
        };
        await expectLater(
          client(smallLimit: 5, largeLimit: 50).uploadFile(file),
          throwsA(isA<VtApiException>()),
        );
        expect(requests.length, 1);
        await expectLater(
          client(largeLimit: 5).uploadFile(file),
          throwsA(isA<VtFileTooLargeException>()),
        );
        await file.writeAsBytes(const []);
        await expectLater(
          client().uploadFile(file),
          throwsA(isA<VtApiException>()),
        );
        expect(requests.length, 1);
      },
    );

    test('reports network failures as typed errors', () async {
      final tempServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final port = tempServer.port;
      await tempServer.close(force: true);
      final vt = VirusTotalClient(
        apiKey: 'test-secret-key',
        baseUrl: 'http://127.0.0.1:$port/api/v3',
        timeout: const Duration(seconds: 3),
      );
      await expectLater(
        vt.lookupFileHash('f' * 64),
        throwsA(isA<VtNetworkException>()),
      );
    });
  });
}
