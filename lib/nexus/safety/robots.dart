import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/safety/page_fetcher.dart' show safetyUserAgent;

const String safetyRobotsProductToken = 'obtainiumnexuslinkscanner';

class RobotsRule {
  final String pattern;
  final bool allow;

  const RobotsRule({required this.pattern, required this.allow});

  bool matches(String pathAndQuery) {
    var value = pattern;
    if (!value.startsWith('/') && !value.startsWith('*')) {
      value = '/$value';
    }
    final endsWithDollar = value.endsWith(r'$');
    if (endsWithDollar) {
      value = value.substring(0, value.length - 1);
    }
    final escaped = RegExp.escape(value).replaceAll(r'\*', '.*');
    final regex = RegExp('^$escaped${endsWithDollar ? r'$' : '.*'}');
    return regex.hasMatch(pathAndQuery);
  }
}

class _RobotsGroup {
  final List<String> agents = [];
  final List<RobotsRule> rules = [];
}

class RobotsRules {
  final List<RobotsRule> rules;
  final bool unrestricted;
  final bool blockedEverything;

  const RobotsRules._({
    this.rules = const [],
    this.unrestricted = false,
    this.blockedEverything = false,
  });

  factory RobotsRules.allowAll() => const RobotsRules._(unrestricted: true);

  factory RobotsRules.disallowAll() =>
      const RobotsRules._(blockedEverything: true);

  bool isAllowed(String pathAndQuery) {
    if (unrestricted) return true;
    if (blockedEverything) return false;
    final path = pathAndQuery.isEmpty ? '/' : pathAndQuery;
    var bestLength = -1;
    var bestAllow = true;
    for (final rule in rules) {
      if (!rule.matches(path)) continue;
      if (rule.pattern.length > bestLength ||
          (rule.pattern.length == bestLength && rule.allow)) {
        bestLength = rule.pattern.length;
        bestAllow = rule.allow;
      }
    }
    return bestLength < 0 ? true : bestAllow;
  }

  factory RobotsRules.parse(String content) {
    final groups = <_RobotsGroup>[];
    _RobotsGroup? current;
    var lastWasAgent = false;
    for (final rawLine in const LineSplitter().convert(content)) {
      var line = rawLine;
      final hash = line.indexOf('#');
      if (hash >= 0) line = line.substring(0, hash);
      line = line.trim();
      if (line.isEmpty) continue;
      final colon = line.indexOf(':');
      if (colon <= 0) continue;
      final field = line.substring(0, colon).trim().toLowerCase();
      final value = line.substring(colon + 1).trim();
      if (field == 'user-agent') {
        if (current == null || !lastWasAgent) {
          current = _RobotsGroup();
          groups.add(current);
        }
        current.agents.add(value.toLowerCase());
        lastWasAgent = true;
      } else if (field == 'allow' || field == 'disallow') {
        lastWasAgent = false;
        if (current == null || value.isEmpty) continue;
        current.rules.add(RobotsRule(pattern: value, allow: field == 'allow'));
      } else {
        lastWasAgent = false;
      }
    }
    final specific = <RobotsRule>[];
    final wildcard = <RobotsRule>[];
    for (final group in groups) {
      final matchesToken = group.agents.any(
        (agent) =>
            agent.isNotEmpty &&
            agent != '*' &&
            safetyRobotsProductToken.startsWith(agent),
      );
      final matchesWildcard = group.agents.contains('*');
      if (matchesToken) {
        specific.addAll(group.rules);
      } else if (matchesWildcard) {
        wildcard.addAll(group.rules);
      }
    }
    final selected = specific.isNotEmpty ? specific : wildcard;
    if (selected.isEmpty) return RobotsRules.allowAll();
    return RobotsRules._(rules: selected);
  }
}

class RobotsFetcher {
  RobotsFetcher({
    required this.client,
    this.timeout = const Duration(seconds: 10),
    this.userAgent = safetyUserAgent,
  });

  final http.Client client;
  final Duration timeout;
  final String userAgent;

  Future<RobotsRules> fetch(Uri target) async {
    final origin = Uri(
      scheme: target.scheme,
      host: target.host,
      port: target.hasPort ? target.port : null,
    );
    final robotsUrl = origin.replace(path: '/robots.txt');
    try {
      final response = await client
          .get(
            robotsUrl,
            headers: {
              'user-agent': userAgent,
              'accept': 'text/plain',
              'accept-encoding': 'identity',
            },
          )
          .timeout(timeout);
      if (response.statusCode == 404 || response.statusCode == 410) {
        return RobotsRules.allowAll();
      }
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return RobotsRules.parse(
          utf8.decode(response.bodyBytes, allowMalformed: true),
        );
      }
      return RobotsRules.disallowAll();
    } on TimeoutException {
      return RobotsRules.disallowAll();
    } catch (_) {
      return RobotsRules.disallowAll();
    }
  }
}

String pathAndQueryOf(Uri url) {
  final path = url.path.isEmpty ? '/' : url.path;
  return url.hasQuery ? '$path?${url.query}' : path;
}
