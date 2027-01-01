import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _normalized(String sql) =>
    sql.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

void main() {
  group('Supabase migrations', () {
    late String sql;

    setUpAll(() {
      final dir = Directory('supabase/migrations');
      expect(dir.existsSync(), isTrue);
      final files =
          dir
              .listSync()
              .whereType<File>()
              .where((file) => file.path.endsWith('.sql'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(files, isNotEmpty);
      sql = _normalized(
        files.map((file) => file.readAsStringSync()).join('\n'),
      );
    });

    const privateTables = [
      'devices',
      'app_records',
      'setting_records',
      'source_records',
      'sync_state',
    ];
    const communityTables = ['community_configs', 'community_config_reports'];

    test('creates every planned table', () {
      for (final table in [...privateTables, ...communityTables]) {
        expect(
          sql,
          contains('create table if not exists public.$table'),
          reason: table,
        );
      }
    });

    test('enables RLS on every table', () {
      for (final table in [...privateTables, ...communityTables]) {
        expect(
          sql,
          contains('alter table public.$table enable row level security'),
          reason: table,
        );
      }
    });

    test('private tables only allow owners to read rows', () {
      for (final table in privateTables) {
        expect(
          sql,
          contains('policy ${table}_select_own on public.$table'),
          reason: table,
        );
        expect(sql, contains('using (auth.uid() = user_id)'), reason: table);
      }
      for (final table in const [
        'app_records',
        'setting_records',
        'source_records',
        'sync_state',
      ]) {
        expect(
          sql,
          contains(
            'revoke insert, update, delete on table public.$table from authenticated',
          ),
          reason: table,
        );
      }
    });

    test('devices policies require the owner on insert and update', () {
      expect(sql, contains('policy devices_insert_own on public.devices'));
      expect(sql, contains('with check (auth.uid() = user_id)'));
      expect(sql, contains('policy devices_update_own on public.devices'));
      expect(sql, contains('policy devices_delete_own on public.devices'));
    });

    test('record triggers set server revision, time and change sequence', () {
      expect(sql, contains('new.revision := 1'));
      expect(sql, contains('new.revision := old.revision + 1'));
      expect(sql, contains('new.updated_at := now()'));
      expect(sql, contains('nextval(\'public.nexus_change_seq\')'));
      for (final table in const [
        'app_records',
        'setting_records',
        'source_records',
      ]) {
        expect(
          sql,
          contains(
            '${table}_prepare_sync_record before insert or update on public.$table',
          ),
          reason: table,
        );
      }
    });

    test('push RPC guards on expected revision and uses auth.uid()', () {
      expect(sql, contains('function public.nexus_push_record'));
      expect(sql, contains('v_user uuid := auth.uid()'));
      expect(
        sql,
        contains('if v_current_revision <> p_expected_revision then'),
      );
      expect(sql, contains('select \'conflict\'::text'));
      expect(sql, contains('select \'applied\'::text'));
      expect(sql, contains('security definer'));
      expect(sql, contains('where r.user_id = \$1'));
    });

    test(
      'pull RPC returns only the caller rows ordered by change sequence',
      () {
        expect(sql, contains('function public.nexus_pull_records'));
        for (final table in const [
          'app_records',
          'setting_records',
          'source_records',
        ]) {
          expect(sql, contains('from public.$table'));
        }
        expect(sql, contains('a.user_id = v_user and a.change_seq > p_cursor'));
        expect(sql, contains('order by t.change_seq asc'));
      },
    );

    test('erase RPC deletes only the caller data and is authenticated-only', () {
      expect(sql, contains('function public.nexus_erase_data()'));
      expect(sql, contains('v_user uuid := auth.uid()'));
      for (final table in privateTables) {
        expect(
          sql,
          contains('delete from public.$table where user_id = v_user'),
          reason: table,
        );
      }
      expect(
        sql,
        contains(
          'revoke all on function public.nexus_erase_data() from public, anon, authenticated',
        ),
      );
      expect(
        sql,
        contains(
          'grant execute on function public.nexus_erase_data() to authenticated',
        ),
      );
    });

    test('cursor RPC is monotonic and RPC grants are restricted', () {
      expect(sql, contains('function public.nexus_save_cursor'));
      expect(
        sql,
        contains(
          'greatest(public.sync_state.last_cursor, excluded.last_cursor)',
        ),
      );
      for (final signature in const [
        'public.nexus_push_record(text, text, bigint, jsonb, boolean)',
        'public.nexus_pull_records(bigint, integer)',
        'public.nexus_save_cursor(uuid, bigint)',
      ]) {
        expect(
          sql,
          contains('revoke all on function $signature from public, anon'),
          reason: signature,
        );
        expect(
          sql,
          contains('grant execute on function $signature to authenticated'),
          reason: signature,
        );
      }
    });

    test('community catalog is read-only for published configs', () {
      expect(sql, contains('policy community_configs_select_published'));
      expect(sql, contains('using (status = \'published\')'));
      expect(sql, contains('policy community_configs_insert_moderator'));
      expect(sql, contains('with check (public.nexus_is_moderator())'));
      expect(sql, contains('policy community_configs_update_moderator'));
      expect(sql, contains('policy community_configs_delete_moderator'));
      expect(
        sql,
        contains(
          '(auth.jwt() -> \'app_metadata\' ->> \'nexus_role\') = \'moderator\'',
        ),
      );
      expect(sql, contains('community_configs_touch_updated_at'));
    });

    test('community reports are owned by the reporter and moderated', () {
      expect(sql, contains('policy community_config_reports_insert_own'));
      expect(sql, contains('with check (auth.uid() = reporter_id)'));
      expect(
        sql,
        contains(
          'using (auth.uid() = reporter_id or public.nexus_is_moderator())',
        ),
      );
      expect(sql, contains('policy community_config_reports_update_moderator'));
      expect(sql, contains('policy community_config_reports_delete_moderator'));
    });

    test('community configs table has status check and indexes', () {
      expect(
        sql,
        contains('check (status in (\'pending\', \'published\', \'hidden\'))'),
      );
      expect(sql, contains('community_configs_status_updated_idx'));
      expect(sql, contains('community_config_reports_config_idx'));
    });
  });

  group('delete-account edge function', () {
    late String source;

    setUpAll(() {
      final file = File('supabase/functions/delete-account/index.ts');
      expect(file.existsSync(), isTrue);
      source = file.readAsStringSync();
    });

    test('derives the user from the verified JWT, never from the body', () {
      expect(source, contains('userClient.auth.getUser()'));
      expect(source, contains('const userId = userData.user.id'));
      expect(source, isNot(contains('req.json()')));
      expect(source, isNot(contains('body.user_id')));
    });

    test(
      'uses the service role only server-side and deletes data and user',
      () {
        expect(source, contains('SUPABASE_SERVICE_ROLE_KEY'));
        expect(source, contains('admin.auth.admin.deleteUser(userId)'));
        for (final table in const [
          'app_records',
          'setting_records',
          'source_records',
          'devices',
          'sync_state',
          'community_config_reports',
        ]) {
          expect(source, contains(table), reason: table);
        }
        expect(source, contains('eq("user_id", userId)'));
        expect(source, contains('eq("reporter_id", userId)'));
      },
    );

    test('rejects missing or invalid authorization', () {
      expect(source, contains('missing_authorization'));
      expect(source, contains('invalid_jwt'));
      expect(source, contains('method_not_allowed'));
    });
  });
}
