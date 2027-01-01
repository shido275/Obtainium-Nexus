import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';
import 'package:obtainium/nexus/cloud/cloud_account_page.dart';
import 'package:obtainium/nexus/cloud/cloud_account_ui_helpers.dart';

String _b64(Map<String, dynamic> value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

String _jwt({String role = 'anon'}) =>
    '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64({'role': role})}.c2ln';

final SupabaseConfig _config = SupabaseConfig(
  projectUrl: 'https://abc.supabase.co',
  anonKey: _jwt(),
);

http.Response _json(Object? body, [int status = 200]) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

CloudSession _session({String email = 'user@example.com'}) => CloudSession(
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
  expiresAt: DateTime.utc(2035, 1, 1),
  userId: 'user-1',
  email: email,
);

Map<String, dynamic> _configRow() => {
  'id': 'cfg-1',
  'created_by': 'mod-1',
  'name': 'Example App',
  'description': 'Config for Example App',
  'config': {
    'id': 'com.example.app',
    'url': 'https://example.com/app',
    'author': 'Example Author',
    'name': 'Example App',
    'preferredApkIndex': 0,
    'additionalSettings': {'trackOnly': false},
    'overrideSource': 'GitHub',
    'categories': ['media'],
  },
  'platform': 'android',
  'tags': ['github'],
  'status': 'published',
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-20T00:00:00Z',
};

Map<String, dynamic> _authBody() => {
  'access_token': 'access-1',
  'refresh_token': 'refresh-1',
  'expires_in': 3600,
  'token_type': 'bearer',
  'user': {'id': 'user-1', 'email': 'user@example.com'},
};

void _useTallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 5000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pumpPage(WidgetTester tester, Widget page) async {
  _useTallView(tester);
  await tester.pumpWidget(MaterialApp(home: page));
  await tester.pumpAndSettle();
}

Finder _dialogButton<T extends Widget>(String label) => find.descendant(
  of: find.byType(AlertDialog),
  matching: find.widgetWithText(T, label),
);

void main() {
  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  group('cloud account UI helpers', () {
    test('builds an app config link from a community config', () {
      final config = CommunityConfig.fromJson(_configRow());
      expect(communityConfigAppUrl(config), 'https://example.com/app');
      expect(communityConfigAuthor(config), 'Example Author');
      expect(communityConfigSourceLabel(config), 'GitHub');
      expect(communityConfigCategories(config), ['media', 'github']);
      expect(communityConfigNotes(config), 'Config for Example App');
      final link = buildCommunityConfigLink(config);
      expect(link, isNotNull);
      final uri = Uri.parse(link!);
      expect(uri.scheme, 'obtainiumnexus');
      expect(uri.host, 'app');
      final payload =
          jsonDecode(Uri.decodeComponent(uri.path.substring(1)))
              as Map<String, dynamic>;
      expect(payload['id'], 'com.example.app');
      expect(payload['url'], 'https://example.com/app');
      expect(payload['name'], 'Example App');
      expect(payload['author'], 'Example Author');
      expect(payload['preferredApkIndex'], 0);
      expect(payload['overrideSource'], 'GitHub');
      expect(jsonDecode(payload['additionalSettings'] as String), {
        'trackOnly': false,
      });
    });

    test('returns null link and falls back for missing fields', () {
      final config = CommunityConfig.fromJson({
        'id': 'cfg-2',
        'name': 'No URL',
        'description': '',
        'config': <String, dynamic>{},
        'tags': <String>[],
        'created_by': 'moderator-1',
      });
      expect(communityConfigAppUrl(config), isNull);
      expect(buildCommunityConfigLink(config), isNull);
      expect(communityConfigAuthor(config), 'moderator-1');
      expect(communityConfigSourceLabel(config), isNull);
      expect(communityConfigNotes(config), isNull);
      expect(communityConfigAppPayload(config)['name'], 'No URL');
    });

    test('file config store persists and clears settings', () async {
      final dir = await Directory.systemTemp.createTemp(
        'nexus_cloud_config_test',
      );
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final store = FileCloudConfigStore.inDirectory(dir);
      expect(await store.load(), isNull);
      await store.save(
        const CloudAccountConfig(
          projectUrl: 'https://abc.supabase.co',
          anonKey: 'anon-key',
        ),
      );
      final loaded = await store.load();
      expect(loaded, isNotNull);
      expect(loaded!.projectUrl, 'https://abc.supabase.co');
      expect(loaded.anonKey, 'anon-key');
      await store.clear();
      expect(await store.load(), isNull);
    });
  });

  group('CloudAccountPage', () {
    testWidgets('signed-out state shows optional note, form and catalog', (
      tester,
    ) async {
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path == '/rest/v1/community_configs') {
            return _json([_configRow()]);
          }
          return _json({'message': 'unexpected request'}, 500);
        }),
        sessionStore: MemoryCloudSessionStore(),
      );
      await _pumpPage(tester, CloudAccountPage(accountService: service));
      expect(find.text(tr('cloudOptionalAccount')), findsOneWidget);
      expect(find.text(tr('cloudAccountFreeSyncNote')), findsOneWidget);
      expect(find.text(tr('cloudSignInDescription')), findsOneWidget);
      expect(find.text(tr('cloudSendCode')), findsOneWidget);
      expect(find.text(tr('cloudVerifyCode')), findsOneWidget);
      expect(find.text('https://abc.supabase.co'), findsOneWidget);
      expect(find.text(_config.anonKey), findsOneWidget);
      expect(find.text('Example App'), findsOneWidget);
      expect(find.text('https://example.com/app'), findsOneWidget);
      expect(find.text(tr('cloudCopyUrl')), findsOneWidget);
      expect(find.text(tr('cloudCopyConfigLink')), findsOneWidget);
      expect(find.text(tr('cloudCommunityReport')), findsOneWidget);
    });

    testWidgets('rejects invalid connection settings', (tester) async {
      await _pumpPage(
        tester,
        CloudAccountPage(configStore: MemoryCloudConfigStore()),
      );
      expect(find.text(tr('cloudNotConfigured')), findsOneWidget);
      expect(find.text(tr('cloudCatalogRequiresConfig')), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudProjectUrl')),
        'http://insecure.example.com',
      );
      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudAnonKey')),
        'not-a-jwt',
      );
      await tester.tap(find.text(tr('cloudSaveConfig')));
      await tester.pumpAndSettle();
      expect(find.text(tr('cloudConfigInvalid')), findsWidgets);

      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudProjectUrl')),
        'https://abc.supabase.co',
      );
      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudAnonKey')),
        _jwt(role: 'service_role'),
      );
      await tester.tap(find.text(tr('cloudSaveConfig')));
      await tester.pumpAndSettle();
      expect(find.text(tr('cloudAnonKeyServiceRole')), findsWidgets);
      expect(find.text(tr('cloudConfigSaved')), findsNothing);
    });

    testWidgets('signed-in user can sign out on all devices', (tester) async {
      final requests = <http.Request>[];
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/auth/v1/logout') {
            return http.Response('', 204);
          }
          if (request.url.path == '/rest/v1/community_configs') {
            return _json([_configRow()]);
          }
          return _json({'message': 'unexpected request'}, 500);
        }),
        sessionStore: MemoryCloudSessionStore(_session()),
      );
      await _pumpPage(tester, CloudAccountPage(accountService: service));
      expect(
        find.text(tr('cloudSignedInAs', args: ['user@example.com'])),
        findsOneWidget,
      );
      expect(find.text(tr('cloudSignInDescription')), findsNothing);

      await tester.tap(find.text(tr('cloudSignOutAll')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(_dialogButton<FilledButton>(tr('cloudSignOutAll')));
      await tester.pumpAndSettle();
      final logout = requests.where((r) => r.url.path == '/auth/v1/logout');
      expect(logout, hasLength(1));
      expect(logout.single.url.queryParameters['scope'], 'global');
      expect(find.text(tr('cloudSignedOut')), findsOneWidget);
      expect(find.text(tr('cloudSignInDescription')), findsOneWidget);
      expect(service.isSignedIn, isFalse);
    });

    testWidgets('signed-in user can delete the account after confirming', (
      tester,
    ) async {
      final requests = <http.Request>[];
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/functions/v1/delete-account') {
            return http.Response('', 204);
          }
          if (request.url.path == '/rest/v1/community_configs') {
            return _json([_configRow()]);
          }
          return _json({'message': 'unexpected request'}, 500);
        }),
        sessionStore: MemoryCloudSessionStore(_session()),
      );
      await _pumpPage(tester, CloudAccountPage(accountService: service));

      await tester.tap(find.text(tr('cloudDeleteAccount')));
      await tester.pumpAndSettle();
      expect(find.text(tr('cloudDeleteAccountWarning')), findsOneWidget);
      await tester.tap(
        _dialogButton<FilledButton>(tr('cloudDeleteAccountConfirm')),
      );
      await tester.pumpAndSettle();
      expect(
        requests.where((r) => r.url.path == '/functions/v1/delete-account'),
        hasLength(1),
      );
      expect(find.text(tr('cloudAccountDeleted')), findsOneWidget);
      expect(find.text(tr('cloudSignInDescription')), findsOneWidget);
      expect(service.isSignedIn, isFalse);
    });

    testWidgets('signed-in user can report a community config', (tester) async {
      final reportBodies = <Map<String, dynamic>>[];
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          if (request.method == 'GET' &&
              request.url.path == '/rest/v1/community_configs') {
            return _json([_configRow()]);
          }
          if (request.method == 'POST' &&
              request.url.path == '/rest/v1/community_config_reports') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            reportBodies.add(body);
            return _json({
              'id': 'report-1',
              'config_id': body['config_id'],
              'reporter_id': body['reporter_id'],
              'reason': body['reason'],
              'details': body['details'],
              'status': 'open',
              'created_at': '2026-12-26T12:00:00Z',
            }, 201);
          }
          return _json({'message': 'unexpected request'}, 500);
        }),
        sessionStore: MemoryCloudSessionStore(_session()),
      );
      await _pumpPage(tester, CloudAccountPage(accountService: service));

      await tester.tap(find.text(tr('cloudCommunityReport')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);

      await tester.tap(_dialogButton<FilledButton>(tr('cloudCommunityReport')));
      await tester.pumpAndSettle();
      expect(find.text(tr('cloudReportReasonRequired')), findsOneWidget);
      expect(reportBodies, isEmpty);

      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudCommunityReportReason')),
        'Broken link',
      );
      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudCommunityReportDetails')),
        'Returns 404',
      );
      await tester.tap(_dialogButton<FilledButton>(tr('cloudCommunityReport')));
      await tester.pumpAndSettle();
      expect(reportBodies, hasLength(1));
      expect(reportBodies.single, {
        'config_id': 'cfg-1',
        'reporter_id': 'user-1',
        'reason': 'Broken link',
        'details': 'Returns 404',
      });
      expect(find.text(tr('cloudCommunityReportSent')), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('signed-out report asks the user to sign in', (tester) async {
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          if (request.url.path == '/rest/v1/community_configs') {
            return _json([_configRow()]);
          }
          return _json({'message': 'unexpected request'}, 500);
        }),
        sessionStore: MemoryCloudSessionStore(),
      );
      await _pumpPage(tester, CloudAccountPage(accountService: service));
      await tester.tap(find.text(tr('cloudCommunityReport')));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(tr('cloudCommunitySignInToReport')), findsOneWidget);
    });

    testWidgets('email code sign-in sends and verifies a code', (tester) async {
      final requests = <http.Request>[];
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/auth/v1/otp') {
            return _json(<String, dynamic>{});
          }
          if (request.url.path == '/auth/v1/verify') {
            return _json(_authBody());
          }
          if (request.url.path == '/rest/v1/community_configs') {
            return _json([_configRow()]);
          }
          return _json({'message': 'unexpected request'}, 500);
        }),
        sessionStore: MemoryCloudSessionStore(),
      );
      await _pumpPage(tester, CloudAccountPage(accountService: service));

      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudEmail')),
        'user@example.com',
      );
      await tester.tap(find.text(tr('cloudSendCode')));
      await tester.pumpAndSettle();
      expect(requests.where((r) => r.url.path == '/auth/v1/otp'), hasLength(1));
      expect(find.text(tr('cloudCodeSent')), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudCode')),
        '123456',
      );
      await tester.tap(find.text(tr('cloudVerifyCode')));
      await tester.pumpAndSettle();
      final verify = requests.where((r) => r.url.path == '/auth/v1/verify');
      expect(verify, hasLength(1));
      expect(jsonDecode(verify.single.body), {
        'type': 'email',
        'email': 'user@example.com',
        'token': '123456',
      });
      expect(
        find.text(tr('cloudSignedInAs', args: ['user@example.com'])),
        findsOneWidget,
      );
      expect(find.text(tr('cloudSignInDescription')), findsNothing);
      expect(service.isSignedIn, isTrue);
    });

    testWidgets('pasting a sign-in link completes the session', (tester) async {
      final requests = <http.Request>[];
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/auth/v1/verify') {
            return _json(_authBody());
          }
          if (request.url.path == '/rest/v1/community_configs') {
            return _json(<Map<String, dynamic>>[]);
          }
          return _json({'message': 'unexpected request'}, 500);
        }),
        sessionStore: MemoryCloudSessionStore(),
      );
      await _pumpPage(tester, CloudAccountPage(accountService: service));

      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudSignInLink')),
        'not a link',
      );
      await tester.tap(find.text(tr('cloudCompleteSignIn')));
      await tester.pumpAndSettle();
      expect(find.text(tr('cloudCallbackInvalid')), findsOneWidget);

      await tester.enterText(
        find.widgetWithText(TextField, tr('cloudSignInLink')),
        'obtainiumnexus://auth-callback?token_hash=hash1&type=email',
      );
      await tester.tap(find.text(tr('cloudCompleteSignIn')));
      await tester.pumpAndSettle();
      final verify = requests.where((r) => r.url.path == '/auth/v1/verify');
      expect(verify, hasLength(1));
      expect(jsonDecode(verify.single.body), {
        'type': 'email',
        'token_hash': 'hash1',
      });
      expect(
        find.text(tr('cloudSignedInAs', args: ['user@example.com'])),
        findsOneWidget,
      );
      expect(find.text(tr('cloudCommunityEmpty')), findsOneWidget);
    });

    testWidgets('catalog load errors show a retry banner', (tester) async {
      var calls = 0;
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          if (request.url.path == '/rest/v1/community_configs') {
            calls++;
            if (calls == 1) return _json({'message': 'Server down'}, 503);
            return _json([_configRow()]);
          }
          return _json({'message': 'unexpected request'}, 500);
        }),
        sessionStore: MemoryCloudSessionStore(),
      );
      await _pumpPage(tester, CloudAccountPage(accountService: service));
      expect(
        find.text(tr('cloudRequestFailed', args: ['Server down'])),
        findsOneWidget,
      );
      await tester.tap(find.text(tr('retry')));
      await tester.pumpAndSettle();
      expect(find.text('Example App'), findsOneWidget);
    });
  });
}
