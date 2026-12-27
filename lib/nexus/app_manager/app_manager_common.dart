import 'dart:convert';
import 'dart:io';

class AppManagerProcessResult {
  final int exitCode;
  final String stdout;
  final String stderr;

  const AppManagerProcessResult({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
  });

  bool get succeeded => exitCode == 0;
}

class AppManagerCommand {
  final String executable;
  final List<String> arguments;
  final bool detached;

  const AppManagerCommand(
    this.executable,
    this.arguments, {
    this.detached = false,
  });

  @override
  bool operator ==(Object other) =>
      other is AppManagerCommand &&
      other.executable == executable &&
      other.detached == detached &&
      _listEquals(other.arguments, arguments);

  @override
  int get hashCode =>
      Object.hash(executable, Object.hashAll(arguments), detached);

  @override
  String toString() =>
      'AppManagerCommand($executable, $arguments, detached: $detached)';
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

typedef AppManagerProcessRunner =
    Future<AppManagerProcessResult> Function(AppManagerCommand command);

enum AppManagerErrorCode {
  unsupportedPlatform,
  unsupportedAction,
  invalidInput,
  consentRequired,
  notFound,
  commandFailed,
}

class AppManagerException implements Exception {
  final AppManagerErrorCode code;
  final String message;
  final AppManagerCommand? command;
  final int? exitCode;
  final String? stderr;

  const AppManagerException({
    required this.code,
    required this.message,
    this.command,
    this.exitCode,
    this.stderr,
  });

  @override
  String toString() => 'AppManagerException(${code.name}): $message';
}

Future<AppManagerProcessResult> defaultAppManagerProcessRunner(
  AppManagerCommand command,
) async {
  if (command.detached) {
    await Process.start(
      command.executable,
      command.arguments,
      runInShell: false,
      mode: ProcessStartMode.detached,
    );
    return const AppManagerProcessResult(exitCode: 0);
  }
  try {
    final result = await Process.run(
      command.executable,
      command.arguments,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      runInShell: false,
    );
    return AppManagerProcessResult(
      exitCode: result.exitCode,
      stdout: (result.stdout as String?) ?? '',
      stderr: (result.stderr as String?) ?? '',
    );
  } on ProcessException catch (e) {
    throw AppManagerException(
      code: AppManagerErrorCode.commandFailed,
      message: 'Could not start ${command.executable}: ${e.message}',
      command: command,
    );
  }
}

class AppManagerOperationResult {
  final List<AppManagerCommand> commands;
  final List<AppManagerProcessResult> results;

  const AppManagerOperationResult({
    required this.commands,
    required this.results,
  });

  bool get succeeded => results.every((r) => r.exitCode == 0);

  int get exitCode => results.isEmpty ? 0 : results.last.exitCode;

  String get stdout => results.isEmpty ? '' : results.last.stdout;

  String get stderr => results.isEmpty ? '' : results.last.stderr;
}

class AppManagerPlan {
  final List<AppManagerCommand> commands;
  final String description;
  final List<String> leftoverPaths;
  final bool requiresConfirmation;

  const AppManagerPlan({
    required this.commands,
    required this.description,
    this.leftoverPaths = const [],
    this.requiresConfirmation = true,
  });

  AppManagerCommand? get primaryCommand =>
      commands.isEmpty ? null : commands.first;
}

String psQuote(String value) => "'${value.replaceAll("'", "''")}'";

String posixQuote(String value) => "'${value.replaceAll("'", "'\\''")}'";

void validateNoControlCharacters(String value, String label) {
  for (final rune in value.runes) {
    if (rune == 0 || rune == 0x7f || (rune >= 1 && rune <= 0x1f)) {
      throw AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid $label: control characters are not allowed.',
      );
    }
  }
}

String validateNonEmptyText(String value, String label) {
  validateNoControlCharacters(value, label);
  if (value.trim().isEmpty) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid $label: a value is required.',
    );
  }
  return value;
}

String validateAbsolutePath(String value, String label) {
  validateNoControlCharacters(value, label);
  if (value.isEmpty || value.trim() != value) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid $label: "$value".',
    );
  }
  final windowsPath = RegExp(r'^[A-Za-z]:[\\/]').hasMatch(value);
  final posixPath = value.startsWith('/');
  if (!windowsPath && !posixPath) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid $label: an absolute path is required.',
    );
  }
  final segments = value.split(RegExp(r'[\\/]'));
  if (segments.contains('..')) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid $label: parent directory segments are not allowed.',
    );
  }
  return value;
}

final RegExp _wingetIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._+-]{0,127}$');
final RegExp _brewTokenPattern = RegExp(
  r'^[A-Za-z0-9][A-Za-z0-9@._+-]{0,127}$',
);
final RegExp _bundleIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,254}$');
final RegExp _masIdPattern = RegExp(r'^[0-9]{1,20}$');

bool isValidWingetId(String value) => _wingetIdPattern.hasMatch(value);

String validateWingetId(String value) {
  validateNoControlCharacters(value, 'winget package ID');
  if (!_wingetIdPattern.hasMatch(value)) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid winget package ID: "$value".',
    );
  }
  return value;
}

String validateBrewToken(String value) {
  validateNoControlCharacters(value, 'Homebrew token');
  if (!_brewTokenPattern.hasMatch(value)) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid Homebrew token: "$value".',
    );
  }
  return value;
}

String validateBundleId(String value) {
  validateNoControlCharacters(value, 'bundle identifier');
  if (!_bundleIdPattern.hasMatch(value)) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid bundle identifier: "$value".',
    );
  }
  return value;
}

String validateMasId(String value) {
  validateNoControlCharacters(value, 'Mac App Store ID');
  if (!_masIdPattern.hasMatch(value)) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid Mac App Store ID: "$value".',
    );
  }
  return value;
}

bool isValidMasId(String value) => _masIdPattern.hasMatch(value);

bool isValidBrewToken(String value) => _brewTokenPattern.hasMatch(value);

enum DesktopUpdateSource { winget, brewCask, brewFormula, macAppStore }

extension DesktopUpdateSourceLabel on DesktopUpdateSource {
  String get label => switch (this) {
    DesktopUpdateSource.winget => 'winget',
    DesktopUpdateSource.brewCask => 'Homebrew Cask',
    DesktopUpdateSource.brewFormula => 'Homebrew',
    DesktopUpdateSource.macAppStore => 'Mac App Store',
  };
}

class DesktopUpdateItem {
  final String id;
  final String name;
  final String? installedVersion;
  final String? availableVersion;
  final DesktopUpdateSource source;

  const DesktopUpdateItem({
    required this.id,
    required this.name,
    this.installedVersion,
    this.availableVersion,
    required this.source,
  });
}

class UpdatePlan {
  final List<DesktopUpdateItem> automatic;
  final List<DesktopUpdateItem> manual;

  const UpdatePlan({required this.automatic, required this.manual});

  bool get hasUpdates => automatic.isNotEmpty || manual.isNotEmpty;

  bool get isEmpty => !hasUpdates;

  int get totalCount => automatic.length + manual.length;
}

UpdatePlan planDesktopUpdates(
  Iterable<DesktopUpdateItem> updates, {
  bool autoInstallConsented = false,
  Set<String> excludedIds = const {},
}) {
  final included = updates
      .where((update) => !excludedIds.contains(update.id))
      .toList();
  if (!autoInstallConsented) {
    return UpdatePlan(automatic: const [], manual: included);
  }
  return UpdatePlan(automatic: included, manual: const []);
}

class ScheduledUpdateSettings {
  final bool enabled;
  final Duration interval;
  final bool notificationsEnabled;
  final bool autoInstallConsented;

  const ScheduledUpdateSettings({
    this.enabled = false,
    this.interval = const Duration(hours: 6),
    this.notificationsEnabled = true,
    this.autoInstallConsented = false,
  });

  bool get canAutoInstall => enabled && autoInstallConsented;

  ScheduledUpdateSettings copyWith({
    bool? enabled,
    Duration? interval,
    bool? notificationsEnabled,
    bool? autoInstallConsented,
  }) {
    return ScheduledUpdateSettings(
      enabled: enabled ?? this.enabled,
      interval: interval ?? this.interval,
      notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
      autoInstallConsented: autoInstallConsented ?? this.autoInstallConsented,
    );
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'intervalSeconds': interval.inSeconds,
    'notificationsEnabled': notificationsEnabled,
    'autoInstallConsented': autoInstallConsented,
  };

  factory ScheduledUpdateSettings.fromJson(Map<String, Object?> json) {
    final seconds = json['intervalSeconds'];
    final interval = seconds is int && seconds > 0
        ? Duration(seconds: seconds)
        : const Duration(hours: 6);
    return ScheduledUpdateSettings(
      enabled: json['enabled'] == true,
      interval: interval,
      notificationsEnabled: json['notificationsEnabled'] != false,
      autoInstallConsented: json['autoInstallConsented'] == true,
    );
  }
}

void ensureConsent(bool confirmed, String action) {
  if (!confirmed) {
    throw AppManagerException(
      code: AppManagerErrorCode.consentRequired,
      message: 'User confirmation is required before $action.',
    );
  }
}
