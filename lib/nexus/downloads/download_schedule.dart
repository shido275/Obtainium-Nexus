class ClockTime {
  ClockTime(this.hour, this.minute) {
    if (hour < 0 || hour > 23) {
      throw ArgumentError.value(hour, 'hour', 'Must be between 0 and 23');
    }
    if (minute < 0 || minute > 59) {
      throw ArgumentError.value(minute, 'minute', 'Must be between 0 and 59');
    }
  }

  final int hour;
  final int minute;

  int get minutesSinceMidnight => hour * 60 + minute;

  static ClockTime? tryParse(String? value) {
    if (value == null) return null;
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(value.trim());
    if (match == null) return null;
    final hour = int.tryParse(match.group(1)!);
    final minute = int.tryParse(match.group(2)!);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return ClockTime(hour, minute);
  }

  String format() =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {'hour': hour, 'minute': minute};

  factory ClockTime.fromJson(Map<String, dynamic> json) {
    return ClockTime(
      (json['hour'] as num?)?.toInt() ?? 0,
      (json['minute'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ClockTime && other.hour == hour && other.minute == minute;

  @override
  int get hashCode => Object.hash(hour, minute);

  @override
  String toString() => format();
}

class TimeWindow {
  const TimeWindow(this.start, this.end);

  final ClockTime start;
  final ClockTime end;

  bool contains(ClockTime time) {
    final t = time.minutesSinceMidnight;
    final s = start.minutesSinceMidnight;
    final e = end.minutesSinceMidnight;
    if (s == e) return true;
    if (s < e) return t >= s && t < e;
    return t >= s || t < e;
  }

  bool containsDateTime(DateTime time) =>
      contains(ClockTime(time.hour, time.minute));

  DateTime nextStartAfter(DateTime now) {
    final today = DateTime(
      now.year,
      now.month,
      now.day,
      start.hour,
      start.minute,
    );
    if (today.isAfter(now)) return today;
    return today.add(const Duration(days: 1));
  }

  Map<String, dynamic> toJson() => {
    'start': start.toJson(),
    'end': end.toJson(),
  };

  factory TimeWindow.fromJson(Map<String, dynamic> json) {
    return TimeWindow(
      ClockTime.fromJson(
        Map<String, dynamic>.from(json['start'] as Map? ?? const {}),
      ),
      ClockTime.fromJson(
        Map<String, dynamic>.from(json['end'] as Map? ?? const {}),
      ),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TimeWindow && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => '${start.format()}-${end.format()}';
}

enum DownloadScheduleReason {
  disabled,
  enabledNoRestriction,
  inWindow,
  outsideWindow,
  beforeStartTime,
  afterStartTime,
}

class DownloadScheduleDecision {
  const DownloadScheduleDecision({
    required this.allowed,
    required this.reason,
    this.nextStartAt,
  });

  final bool allowed;
  final DownloadScheduleReason reason;
  final DateTime? nextStartAt;
}

class DownloadSchedule {
  const DownloadSchedule({this.enabled = false, this.window, this.startAt});

  static const disabled = DownloadSchedule();

  final bool enabled;
  final TimeWindow? window;
  final ClockTime? startAt;

  DownloadScheduleDecision evaluate(DateTime now) {
    if (!enabled) {
      return const DownloadScheduleDecision(
        allowed: true,
        reason: DownloadScheduleReason.disabled,
      );
    }
    final time = ClockTime(now.hour, now.minute);
    final activityWindow = window;
    if (activityWindow != null) {
      if (activityWindow.contains(time)) {
        return const DownloadScheduleDecision(
          allowed: true,
          reason: DownloadScheduleReason.inWindow,
        );
      }
      return DownloadScheduleDecision(
        allowed: false,
        reason: DownloadScheduleReason.outsideWindow,
        nextStartAt: activityWindow.nextStartAfter(now),
      );
    }
    final start = startAt;
    if (start != null) {
      if (time.minutesSinceMidnight >= start.minutesSinceMidnight) {
        return const DownloadScheduleDecision(
          allowed: true,
          reason: DownloadScheduleReason.afterStartTime,
        );
      }
      return DownloadScheduleDecision(
        allowed: false,
        reason: DownloadScheduleReason.beforeStartTime,
        nextStartAt: DateTime(
          now.year,
          now.month,
          now.day,
          start.hour,
          start.minute,
        ),
      );
    }
    return const DownloadScheduleDecision(
      allowed: true,
      reason: DownloadScheduleReason.enabledNoRestriction,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'window': window?.toJson(),
    'startAt': startAt?.toJson(),
  };

  factory DownloadSchedule.fromJson(Map<String, dynamic> json) {
    final rawWindow = json['window'];
    final rawStartAt = json['startAt'];
    return DownloadSchedule(
      enabled: json['enabled'] == true,
      window: rawWindow is Map
          ? TimeWindow.fromJson(Map<String, dynamic>.from(rawWindow))
          : null,
      startAt: rawStartAt is Map
          ? ClockTime.fromJson(Map<String, dynamic>.from(rawStartAt))
          : null,
    );
  }
}

class DownloadSettings {
  const DownloadSettings({
    this.autoStartOnBoot = false,
    this.silentMode = false,
    this.maxConcurrent = 2,
    this.defaultSegments = 4,
    this.schedule = DownloadSchedule.disabled,
  });

  final bool autoStartOnBoot;
  final bool silentMode;
  final int maxConcurrent;
  final int defaultSegments;
  final DownloadSchedule schedule;

  DownloadSettings copyWith({
    bool? autoStartOnBoot,
    bool? silentMode,
    int? maxConcurrent,
    int? defaultSegments,
    DownloadSchedule? schedule,
  }) {
    return DownloadSettings(
      autoStartOnBoot: autoStartOnBoot ?? this.autoStartOnBoot,
      silentMode: silentMode ?? this.silentMode,
      maxConcurrent: maxConcurrent ?? this.maxConcurrent,
      defaultSegments: defaultSegments ?? this.defaultSegments,
      schedule: schedule ?? this.schedule,
    );
  }

  Map<String, dynamic> toJson() => {
    'autoStartOnBoot': autoStartOnBoot,
    'silentMode': silentMode,
    'maxConcurrent': maxConcurrent,
    'defaultSegments': defaultSegments,
    'schedule': schedule.toJson(),
  };

  factory DownloadSettings.fromJson(Map<String, dynamic> json) {
    final maxConcurrent = (json['maxConcurrent'] as num?)?.toInt() ?? 2;
    final defaultSegments = (json['defaultSegments'] as num?)?.toInt() ?? 4;
    return DownloadSettings(
      autoStartOnBoot: json['autoStartOnBoot'] == true,
      silentMode: json['silentMode'] == true,
      maxConcurrent: maxConcurrent < 1 ? 1 : maxConcurrent,
      defaultSegments: defaultSegments < 1 ? 1 : defaultSegments,
      schedule: json['schedule'] is Map
          ? DownloadSchedule.fromJson(
              Map<String, dynamic>.from(json['schedule'] as Map),
            )
          : DownloadSchedule.disabled,
    );
  }
}
