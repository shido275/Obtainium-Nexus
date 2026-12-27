import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/sync/sync_engine.dart';
import 'package:obtainium/nexus/sync/sync_models.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';

Map<String, dynamic> _sharedApp(
  String id, {
  bool pinned = false,
  bool disabled = false,
  List<String> categories = const [],
  String? skippedVersion,
  Map<String, dynamic> settings = const {},
}) => {
  'id': id,
  'url': 'https://example.com/$id',
  'overrideSource': null,
  'preferredApkIndex': 0,
  'pinned': pinned,
  'disabled': disabled,
  'categories': categories,
  'skippedVersion': skippedVersion,
  'additionalSettings': jsonEncode(settings),
};

void main() {
  const engine = SyncEngine();
  final baseTime = DateTime.utc(2026, 1, 1, 12);

  group('initial and incremental sync', () {
    test('pushes local apps and portable settings at revision 1', () {
      final plan = engine.plan(
        localApps: {
          'com.example.one': _sharedApp(
            'com.example.one',
            pinned: true,
            settings: const {'trackOnly': true, 'github-creds': 'secret'},
          ),
        },
        localSettings: {
          'themeColor': 123,
          'categories': '{}',
          'exportDir': '/home/user/exports',
          'github-creds': 'token',
        },
        remote: null,
        state: SyncState(),
        now: baseTime,
      );
      expect(plan.hasRemoteChanges, isTrue);
      expect(plan.pushedCount, 3);
      expect(plan.appliedCount, 0);
      expect(plan.conflictCount, 0);
      expect(plan.appUpserts, isEmpty);
      expect(plan.appDeletes, isEmpty);
      expect(plan.settingUpserts, isEmpty);
      expect(plan.document.documentRevision, 1);
      final appRecord = plan.document.apps['com.example.one']!;
      expect(appRecord.revision, 1);
      expect(appRecord.updatedAt, baseTime.toIso8601String());
      expect(appRecord.isDeleted, isFalse);
      final payload = appRecord.payload as Map<String, dynamic>;
      expect(payload['pinned'], isTrue);
      final settings =
          jsonDecode(payload['additionalSettings'] as String) as Map;
      expect(settings, {'trackOnly': true});
      expect(plan.document.settings.keys.toSet(), {'themeColor', 'categories'});
      expect(plan.document.settings['themeColor']!.payload, 123);
      expect(plan.document.settings.containsKey('exportDir'), isFalse);
      expect(plan.document.settings.containsKey('github-creds'), isFalse);
      expect(plan.state.apps['com.example.one']!.present, isTrue);
      expect(plan.state.apps['com.example.one']!.revision, 1);
      expect(plan.state.settings['themeColor']!.revision, 1);
    });

    test('does nothing when local and remote match the base', () {
      final first = engine.plan(
        localApps: {'com.example.one': _sharedApp('com.example.one')},
        localSettings: {'themeColor': 123},
        remote: null,
        state: SyncState(),
        now: baseTime,
      );
      final second = engine.plan(
        localApps: {'com.example.one': _sharedApp('com.example.one')},
        localSettings: {'themeColor': 123},
        remote: first.document,
        state: first.state,
        now: baseTime.add(const Duration(minutes: 5)),
      );
      expect(second.hasRemoteChanges, isFalse);
      expect(second.pushedCount, 0);
      expect(second.appliedCount, 0);
      expect(second.conflictCount, 0);
      expect(second.document.documentRevision, 1);
    });

    test('pulls remote changes to a fresh device without pushing', () {
      final first = engine.plan(
        localApps: {
          'com.example.one': _sharedApp('com.example.one', pinned: true),
        },
        localSettings: {'themeColor': 123},
        remote: null,
        state: SyncState(),
        now: baseTime,
      );
      final pull = engine.plan(
        localApps: {},
        localSettings: {},
        remote: first.document,
        state: SyncState(),
        now: baseTime.add(const Duration(minutes: 1)),
      );
      expect(pull.hasRemoteChanges, isFalse);
      expect(pull.pushedCount, 0);
      expect(pull.remotePulledCount, 2);
      expect(pull.appUpserts.keys, ['com.example.one']);
      expect(pull.appUpserts['com.example.one']!['pinned'], isTrue);
      expect(pull.settingUpserts, {'themeColor': 123});
      expect(pull.state.apps['com.example.one']!.revision, 1);
      final settled = engine.plan(
        localApps: {'com.example.one': pull.appUpserts['com.example.one']!},
        localSettings: {'themeColor': 123},
        remote: first.document,
        state: pull.state,
        now: baseTime.add(const Duration(minutes: 2)),
      );
      expect(settled.hasRemoteChanges, isFalse);
      expect(settled.appliedCount, 0);
      expect(settled.conflictCount, 0);
    });

    test('merges sequential edits from two devices without conflicts', () {
      final initial = engine.plan(
        localApps: {'com.example.one': _sharedApp('com.example.one')},
        localSettings: {'themeColor': 1},
        remote: null,
        state: SyncState(),
        now: baseTime,
      );
      final appsA = <String, Map<String, dynamic>>{
        'com.example.one': _sharedApp('com.example.one'),
      };
      final settingsA = <String, Object?>{'themeColor': 1};
      final pullB = engine.plan(
        localApps: {},
        localSettings: {},
        remote: initial.document,
        state: SyncState(),
        now: baseTime.add(const Duration(minutes: 1)),
      );
      final appsB = <String, Map<String, dynamic>>{
        'com.example.one': Map<String, dynamic>.from(
          pullB.appUpserts['com.example.one']!,
        ),
      };
      final settingsB = <String, Object?>{
        'themeColor': pullB.settingUpserts['themeColor'],
      };
      appsB['com.example.one'] = _sharedApp('com.example.one', pinned: true);
      final pushB = engine.plan(
        localApps: appsB,
        localSettings: settingsB,
        remote: initial.document,
        state: pullB.state,
        now: baseTime.add(const Duration(minutes: 2)),
      );
      expect(pushB.pushedCount, 1);
      expect(pushB.conflictCount, 0);
      expect(pushB.document.documentRevision, 2);
      expect(pushB.document.apps['com.example.one']!.revision, 2);
      final pullA = engine.plan(
        localApps: appsA,
        localSettings: settingsA,
        remote: pushB.document,
        state: initial.state,
        now: baseTime.add(const Duration(minutes: 3)),
      );
      expect(pullA.hasRemoteChanges, isFalse);
      expect(pullA.conflictCount, 0);
      expect(pullA.appUpserts['com.example.one']!['pinned'], isTrue);
      expect(pullA.settingUpserts, isEmpty);
      final localAfterPull = Map<String, Map<String, dynamic>>.from(appsA)
        ..['com.example.one'] = pullA.appUpserts['com.example.one']!;
      localAfterPull['com.example.one'] = _sharedApp(
        'com.example.one',
        pinned: true,
        categories: const ['tools'],
      );
      final pushA = engine.plan(
        localApps: localAfterPull,
        localSettings: settingsA,
        remote: pushB.document,
        state: pullA.state,
        now: baseTime.add(const Duration(minutes: 4)),
      );
      expect(pushA.pushedCount, 1);
      expect(pushA.document.apps['com.example.one']!.revision, 3);
      expect(pushA.state.conflicts, isEmpty);
      final pullB2 = engine.plan(
        localApps: appsB,
        localSettings: settingsB,
        remote: pushA.document,
        state: pushB.state,
        now: baseTime.add(const Duration(minutes: 5)),
      );
      expect(pullB2.conflictCount, 0);
      expect((pullB2.appUpserts['com.example.one']!['categories'] as List), [
        'tools',
      ]);
    });
  });

  group('conflicts and resolution', () {
    late SyncDocument baseDocument;
    late SyncState deviceAState;
    late Map<String, Map<String, dynamic>> deviceAApps;

    setUp(() {
      final initial = engine.plan(
        localApps: {'com.example.one': _sharedApp('com.example.one')},
        localSettings: {'themeColor': 1},
        remote: null,
        state: SyncState(),
        now: baseTime,
      );
      baseDocument = initial.document;
      deviceAState = initial.state;
      deviceAApps = {'com.example.one': _sharedApp('com.example.one')};
    });

    SyncPlan pushFromDeviceB({
      required Map<String, dynamic> app,
      Map<String, Object?> settings = const {},
      DateTime? now,
    }) {
      final pull = engine.plan(
        localApps: {},
        localSettings: {},
        remote: baseDocument,
        state: SyncState(),
        now: baseTime.add(const Duration(minutes: 1)),
      );
      final localBApps = Map<String, Map<String, dynamic>>.from(pull.appUpserts)
        ..['com.example.one'] = app;
      final localBSettings = <String, Object?>{
        ...pull.settingUpserts,
        ...settings,
      };
      return engine.plan(
        localApps: localBApps,
        localSettings: localBSettings,
        remote: baseDocument,
        state: pull.state,
        now: now ?? baseTime.add(const Duration(minutes: 2)),
      );
    }

    test('reports a conflict instead of overwriting either side', () {
      final pushB = pushFromDeviceB(
        app: _sharedApp('com.example.one', categories: const ['game']),
        now: DateTime.utc(2030, 1, 1),
      );
      final localA = {
        'com.example.one': _sharedApp('com.example.one', pinned: true),
      };
      final plan = engine.plan(
        localApps: localA,
        localSettings: {'themeColor': 1},
        remote: pushB.document,
        state: deviceAState,
        now: DateTime.utc(2020, 1, 1),
      );
      expect(plan.hasRemoteChanges, isFalse);
      expect(plan.appUpserts, isEmpty);
      expect(plan.appDeletes, isEmpty);
      expect(plan.conflictCount, 1);
      final conflict = plan.state.conflicts.single;
      expect(conflict.kind, SyncRecordKind.app);
      expect(conflict.id, 'com.example.one');
      expect(conflict.localPresent, isTrue);
      expect(conflict.cloudPresent, isTrue);
      expect((conflict.localPayload as Map)['pinned'], isTrue);
      expect((conflict.cloudPayload as Map)['categories'], ['game']);
      expect(conflict.baseRevision, 1);
      expect(conflict.cloudRevision, 2);
      expect(plan.document.apps['com.example.one']!.revision, 2);
      expect(
        (plan.document.apps['com.example.one']!.payload as Map)['categories'],
        ['game'],
      );
    });

    test('keeping the local copy pushes it as the next revision', () {
      final pushB = pushFromDeviceB(
        app: _sharedApp('com.example.one', categories: const ['game']),
      );
      final localA = {
        'com.example.one': _sharedApp('com.example.one', pinned: true),
      };
      final conflicted = engine.plan(
        localApps: localA,
        localSettings: {'themeColor': 1},
        remote: pushB.document,
        state: deviceAState,
        now: baseTime.add(const Duration(minutes: 3)),
      );
      final resolved = engine.stateWithResolvedConflict(
        state: conflicted.state,
        conflict: conflicted.state.conflicts.single,
      );
      expect(resolved.conflicts, isEmpty);
      expect(resolved.apps['com.example.one']!.revision, 2);
      expect((resolved.apps['com.example.one']!.payload as Map)['categories'], [
        'game',
      ]);
      final pushA = engine.plan(
        localApps: localA,
        localSettings: {'themeColor': 1},
        remote: pushB.document,
        state: resolved,
        now: baseTime.add(const Duration(minutes: 4)),
      );
      expect(pushA.conflictCount, 0);
      expect(pushA.hasRemoteChanges, isTrue);
      expect(pushA.pushedCount, 1);
      final record = pushA.document.apps['com.example.one']!;
      expect(record.revision, 3);
      expect((record.payload as Map)['pinned'], isTrue);
      expect((record.payload as Map)['categories'], isEmpty);
      expect(pushA.document.documentRevision, 3);
    });

    test('keeping the cloud copy applies it locally and needs no push', () {
      final pushB = pushFromDeviceB(
        app: _sharedApp('com.example.one', categories: const ['game']),
      );
      final localA = {
        'com.example.one': _sharedApp('com.example.one', pinned: true),
      };
      final conflicted = engine.plan(
        localApps: localA,
        localSettings: {'themeColor': 1},
        remote: pushB.document,
        state: deviceAState,
        now: baseTime.add(const Duration(minutes: 3)),
      );
      final conflict = conflicted.state.conflicts.single;
      final resolved = engine.stateWithResolvedConflict(
        state: conflicted.state,
        conflict: conflict,
      );
      final cloudCopy = Map<String, dynamic>.from(conflict.cloudPayload as Map);
      final localAfter = {'com.example.one': cloudCopy};
      final settled = engine.plan(
        localApps: localAfter,
        localSettings: {'themeColor': 1},
        remote: pushB.document,
        state: resolved,
        now: baseTime.add(const Duration(minutes: 4)),
      );
      expect(settled.conflictCount, 0);
      expect(settled.hasRemoteChanges, isFalse);
      expect(settled.appUpserts, isEmpty);
    });

    test('setting conflicts resolve independently from app conflicts', () {
      final pushB = pushFromDeviceB(
        app: _sharedApp('com.example.one'),
        settings: {'themeColor': 3},
      );
      final plan = engine.plan(
        localApps: deviceAApps,
        localSettings: {'themeColor': 2},
        remote: pushB.document,
        state: deviceAState,
        now: baseTime.add(const Duration(minutes: 3)),
      );
      expect(plan.conflictCount, 1);
      final conflict = plan.state.conflicts.single;
      expect(conflict.kind, SyncRecordKind.setting);
      expect(conflict.id, 'themeColor');
      expect(conflict.localPayload, 2);
      expect(conflict.cloudPayload, 3);
      final resolved = engine.stateWithResolvedConflict(
        state: plan.state,
        conflict: conflict,
      );
      final pushA = engine.plan(
        localApps: deviceAApps,
        localSettings: {'themeColor': 2},
        remote: pushB.document,
        state: resolved,
        now: baseTime.add(const Duration(minutes: 4)),
      );
      expect(pushA.conflictCount, 0);
      expect(pushA.pushedCount, 1);
      expect(pushA.document.settings['themeColor']!.revision, 3);
      expect(pushA.document.settings['themeColor']!.payload, 2);
    });

    test(
      'maps unknown remote settings without applying them and keeps them',
      () {
        final remote = baseDocument.copyWith(
          settings: {
            ...baseDocument.settings,
            'futureSetting': const SyncRecord(
              revision: 4,
              updatedAt: '2026-01-01T00:00:00.000Z',
              payload: 'future',
            ),
          },
        );
        final plan = engine.plan(
          localApps: deviceAApps,
          localSettings: {'themeColor': 1},
          remote: remote,
          state: deviceAState,
          now: baseTime.add(const Duration(minutes: 3)),
        );
        expect(plan.settingUpserts, isEmpty);
        expect(plan.settingDeletes, isEmpty);
        expect(plan.conflictCount, 0);
        expect(plan.document.settings['futureSetting']!.payload, 'future');
        expect(plan.document.settings['futureSetting']!.revision, 4);
      },
    );
  });

  group('tombstones and deletions', () {
    late SyncDocument baseDocument;
    late SyncState baseState;

    setUp(() {
      final initial = engine.plan(
        localApps: {
          'com.example.one': _sharedApp('com.example.one'),
          'com.example.two': _sharedApp('com.example.two'),
        },
        localSettings: const {},
        remote: null,
        state: SyncState(),
        now: baseTime,
      );
      baseDocument = initial.document;
      baseState = initial.state;
    });

    test('pushes a tombstone and syncs the deletion to another device', () {
      final deletePlan = engine.plan(
        localApps: {'com.example.two': _sharedApp('com.example.two')},
        localSettings: const {},
        remote: baseDocument,
        state: baseState,
        now: baseTime.add(const Duration(minutes: 1)),
      );
      expect(deletePlan.hasRemoteChanges, isTrue);
      expect(deletePlan.pushedCount, 1);
      expect(deletePlan.appDeletes, isEmpty);
      final tombstone = deletePlan.document.apps['com.example.one']!;
      expect(tombstone.isDeleted, isTrue);
      expect(
        tombstone.deletedAt,
        baseTime.add(const Duration(minutes: 1)).toIso8601String(),
      );
      expect(tombstone.revision, 2);
      expect(deletePlan.state.apps['com.example.one']!.present, isFalse);
      expect(deletePlan.state.apps['com.example.one']!.revision, 2);

      final pull = engine.plan(
        localApps: {
          'com.example.one': _sharedApp('com.example.one'),
          'com.example.two': _sharedApp('com.example.two'),
        },
        localSettings: const {},
        remote: deletePlan.document,
        state: baseState,
        now: baseTime.add(const Duration(minutes: 2)),
      );
      expect(pull.appDeletes, ['com.example.one']);
      expect(pull.appUpserts, isEmpty);
      expect(pull.conflictCount, 0);
      expect(pull.state.apps['com.example.one']!.present, isFalse);
      final settled = engine.plan(
        localApps: {'com.example.two': _sharedApp('com.example.two')},
        localSettings: const {},
        remote: deletePlan.document,
        state: pull.state,
        now: baseTime.add(const Duration(minutes: 3)),
      );
      expect(settled.hasRemoteChanges, isFalse);
      expect(settled.appliedCount, 0);
      expect(settled.document.apps.containsKey('com.example.one'), isTrue);
      expect(settled.document.apps['com.example.one']!.isDeleted, isTrue);
    });

    test('conflicts when one device deletes and the other edits', () {
      final pushEdit = engine.plan(
        localApps: {
          'com.example.one': _sharedApp('com.example.one', pinned: true),
          'com.example.two': _sharedApp('com.example.two'),
        },
        localSettings: const {},
        remote: baseDocument,
        state: baseState,
        now: baseTime.add(const Duration(minutes: 1)),
      );
      final conflictPlan = engine.plan(
        localApps: {'com.example.two': _sharedApp('com.example.two')},
        localSettings: const {},
        remote: pushEdit.document,
        state: baseState,
        now: baseTime.add(const Duration(minutes: 2)),
      );
      expect(conflictPlan.conflictCount, 1);
      final conflict = conflictPlan.state.conflicts.single;
      expect(conflict.localPresent, isFalse);
      expect(conflict.cloudPresent, isTrue);
      expect((conflict.cloudPayload as Map)['pinned'], isTrue);
      expect(conflict.cloudRevision, 2);

      final resolved = engine.stateWithResolvedConflict(
        state: conflictPlan.state,
        conflict: conflict,
      );
      final pushDelete = engine.plan(
        localApps: {'com.example.two': _sharedApp('com.example.two')},
        localSettings: const {},
        remote: pushEdit.document,
        state: resolved,
        now: baseTime.add(const Duration(minutes: 3)),
      );
      expect(pushDelete.pushedCount, 1);
      final tombstone = pushDelete.document.apps['com.example.one']!;
      expect(tombstone.isDeleted, isTrue);
      expect(tombstone.revision, 3);
    });

    test('keep-local resurrects an app deleted in the cloud', () {
      final deleteCloud = engine.plan(
        localApps: {'com.example.two': _sharedApp('com.example.two')},
        localSettings: const {},
        remote: baseDocument,
        state: baseState,
        now: baseTime.add(const Duration(minutes: 1)),
      );
      final conflictPlan = engine.plan(
        localApps: {
          'com.example.one': _sharedApp('com.example.one', pinned: true),
          'com.example.two': _sharedApp('com.example.two'),
        },
        localSettings: const {},
        remote: deleteCloud.document,
        state: baseState,
        now: baseTime.add(const Duration(minutes: 2)),
      );
      expect(conflictPlan.conflictCount, 1);
      final conflict = conflictPlan.state.conflicts.single;
      expect(conflict.localPresent, isTrue);
      expect(conflict.cloudPresent, isFalse);
      final resolved = engine.stateWithResolvedConflict(
        state: conflictPlan.state,
        conflict: conflict,
      );
      final pushLocal = engine.plan(
        localApps: {
          'com.example.one': _sharedApp('com.example.one', pinned: true),
          'com.example.two': _sharedApp('com.example.two'),
        },
        localSettings: const {},
        remote: deleteCloud.document,
        state: resolved,
        now: baseTime.add(const Duration(minutes: 3)),
      );
      expect(pushLocal.conflictCount, 0);
      expect(pushLocal.pushedCount, 1);
      final record = pushLocal.document.apps['com.example.one']!;
      expect(record.isDeleted, isFalse);
      expect(record.revision, 3);
      expect((record.payload as Map)['pinned'], isTrue);
    });
  });
}
