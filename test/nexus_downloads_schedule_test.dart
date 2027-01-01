import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/downloads/download_schedule.dart';

void main() {
  group('ClockTime and TimeWindow', () {
    test('parses and formats clock times', () {
      expect(ClockTime.tryParse('09:05'), ClockTime(9, 5));
      expect(ClockTime.tryParse('23:59'), ClockTime(23, 59));
      expect(ClockTime.tryParse('24:00'), isNull);
      expect(ClockTime.tryParse('9:5'), isNull);
      expect(ClockTime.tryParse('bad'), isNull);
      expect(ClockTime(7, 3).format(), '07:03');
      expect(() => ClockTime(24, 0), throwsArgumentError);
      expect(() => ClockTime(0, 60), throwsArgumentError);
    });

    test('handles same-day, overnight and equal window bounds', () {
      final dayWindow = TimeWindow(ClockTime(9, 0), ClockTime(17, 0));
      expect(dayWindow.contains(ClockTime(8, 59)), isFalse);
      expect(dayWindow.contains(ClockTime(9, 0)), isTrue);
      expect(dayWindow.contains(ClockTime(16, 59)), isTrue);
      expect(dayWindow.contains(ClockTime(17, 0)), isFalse);

      final nightWindow = TimeWindow(ClockTime(23, 0), ClockTime(6, 0));
      expect(nightWindow.contains(ClockTime(22, 59)), isFalse);
      expect(nightWindow.contains(ClockTime(23, 0)), isTrue);
      expect(nightWindow.contains(ClockTime(0, 0)), isTrue);
      expect(nightWindow.contains(ClockTime(5, 59)), isTrue);
      expect(nightWindow.contains(ClockTime(6, 0)), isFalse);

      final alwaysWindow = TimeWindow(ClockTime(12, 0), ClockTime(12, 0));
      expect(alwaysWindow.contains(ClockTime(3, 0)), isTrue);
    });

    test('computes the next window start across midnight', () {
      final nightWindow = TimeWindow(ClockTime(23, 0), ClockTime(6, 0));
      final afternoon = DateTime(2026, 3, 4, 14, 30);
      expect(nightWindow.nextStartAfter(afternoon), DateTime(2026, 3, 4, 23));
      final morning = DateTime(2026, 3, 4, 7, 0);
      expect(nightWindow.nextStartAfter(morning), DateTime(2026, 3, 4, 23));
      final lateNight = DateTime(2026, 3, 4, 23, 30);
      expect(lateNight.isAfter(afternoon), isTrue);
      expect(nightWindow.nextStartAfter(lateNight), DateTime(2026, 3, 5, 23));
      final beforeStart = DateTime(2026, 3, 4, 22, 59);
      expect(nightWindow.nextStartAfter(beforeStart), DateTime(2026, 3, 4, 23));
    });
  });

  group('DownloadSchedule', () {
    test('disabled schedule always allows downloads', () {
      final decision = DownloadSchedule.disabled.evaluate(
        DateTime(2026, 1, 1, 3, 0),
      );
      expect(decision.allowed, isTrue);
      expect(decision.reason, DownloadScheduleReason.disabled);
      expect(decision.nextStartAt, isNull);
    });

    test('window schedule allows only inside the window', () {
      final schedule = DownloadSchedule(
        enabled: true,
        window: TimeWindow(ClockTime(23, 0), ClockTime(6, 0)),
      );
      final outside = schedule.evaluate(DateTime(2026, 2, 2, 12, 0));
      expect(outside.allowed, isFalse);
      expect(outside.reason, DownloadScheduleReason.outsideWindow);
      expect(outside.nextStartAt, DateTime(2026, 2, 2, 23, 0));

      final inside = schedule.evaluate(DateTime(2026, 2, 2, 23, 15));
      expect(inside.allowed, isTrue);
      expect(inside.reason, DownloadScheduleReason.inWindow);
      expect(inside.nextStartAt, isNull);

      final earlyMorning = schedule.evaluate(DateTime(2026, 2, 2, 0, 30));
      expect(earlyMorning.allowed, isTrue);
    });

    test('start time schedule waits until the daily start time', () {
      final schedule = DownloadSchedule(
        enabled: true,
        startAt: ClockTime(20, 0),
      );
      final before = schedule.evaluate(DateTime(2026, 2, 2, 19, 59));
      expect(before.allowed, isFalse);
      expect(before.reason, DownloadScheduleReason.beforeStartTime);
      expect(before.nextStartAt, DateTime(2026, 2, 2, 20, 0));

      final at = schedule.evaluate(DateTime(2026, 2, 2, 20, 0));
      expect(at.allowed, isTrue);
      expect(at.reason, DownloadScheduleReason.afterStartTime);

      final after = schedule.evaluate(DateTime(2026, 2, 2, 23, 59));
      expect(after.allowed, isTrue);
    });

    test('enabled schedule with no window allows all day', () {
      final decision = const DownloadSchedule(
        enabled: true,
      ).evaluate(DateTime(2026, 2, 2, 10, 0));
      expect(decision.allowed, isTrue);
      expect(decision.reason, DownloadScheduleReason.enabledNoRestriction);
    });

    test('round-trips through JSON', () {
      final schedule = DownloadSchedule(
        enabled: true,
        window: TimeWindow(ClockTime(22, 30), ClockTime(6, 15)),
        startAt: ClockTime(8, 0),
      );
      final restored = DownloadSchedule.fromJson(schedule.toJson());
      expect(restored.enabled, isTrue);
      expect(restored.window, schedule.window);
      expect(restored.startAt, schedule.startAt);

      final settings = DownloadSettings(
        autoStartOnBoot: true,
        silentMode: true,
        maxConcurrent: 3,
        defaultSegments: 6,
        schedule: schedule,
      );
      final restoredSettings = DownloadSettings.fromJson(settings.toJson());
      expect(restoredSettings.autoStartOnBoot, isTrue);
      expect(restoredSettings.silentMode, isTrue);
      expect(restoredSettings.maxConcurrent, 3);
      expect(restoredSettings.defaultSegments, 6);
      expect(restoredSettings.schedule.window, schedule.window);
      expect(restoredSettings.schedule.startAt, schedule.startAt);
      expect(DownloadSettings.fromJson(const {}).maxConcurrent, 2);
    });
  });
}
