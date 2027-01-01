import 'package:obtainium/nexus/safety/virus_total_exceptions.dart';

class VirusTotalRateLimiter {
  VirusTotalRateLimiter({
    DateTime Function()? now,
    this.perMinute = 4,
    this.perDay = 500,
  }) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final int perMinute;
  final int perDay;
  final List<DateTime> _recent = [];
  DateTime? _dayKey;
  int _dayCount = 0;

  int get remainingToday {
    final now = _now().toUtc();
    _rollDay(now);
    return perDay - _dayCount;
  }

  int get remainingThisMinute {
    final now = _now().toUtc();
    _recent.removeWhere(
      (timestamp) => now.difference(timestamp) >= const Duration(minutes: 1),
    );
    return perMinute - _recent.length;
  }

  void consume() {
    final now = _now().toUtc();
    _rollDay(now);
    _recent.removeWhere(
      (timestamp) => now.difference(timestamp) >= const Duration(minutes: 1),
    );
    if (_dayCount >= perDay) {
      throw VtRateLimitException(
        'VirusTotal daily request limit reached',
        retryAfter: _nextDay(now),
        dailyLimit: true,
      );
    }
    if (_recent.length >= perMinute) {
      final oldest = _recent.first;
      throw VtRateLimitException(
        'VirusTotal per-minute request limit reached',
        retryAfter: oldest.add(const Duration(minutes: 1)).difference(now),
        dailyLimit: false,
      );
    }
    _recent.add(now);
    _dayCount++;
  }

  void _rollDay(DateTime now) {
    final day = DateTime.utc(now.year, now.month, now.day);
    if (_dayKey != day) {
      _dayKey = day;
      _dayCount = 0;
    }
  }

  Duration _nextDay(DateTime now) {
    final tomorrow = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 1));
    return tomorrow.difference(now);
  }
}
