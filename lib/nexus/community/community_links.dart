import 'dart:convert';

import 'package:obtainium/models/app.dart';

const String crowdsourcedConfigsUrl = 'https://apps.obtainium.imranr.dev/';
const String crowdsourcedConfigRedirectBase =
    'https://apps.obtainium.imranr.dev/redirect?r=';
const String crowdsourcedConfigLegacyScheme = 'obtainium';

Map<String, dynamic> buildCrowdsourcedConfigPayload(App app) => {
  'id': app.id,
  'url': app.url,
  'author': app.author,
  'name': app.name,
  'preferredApkIndex': app.preferredApkIndex,
  'additionalSettings': jsonEncode(app.additionalSettings),
  'overrideSource': app.overrideSource,
};

String buildCrowdsourcedConfigShareLink(App app) {
  final encodedPayload = Uri.encodeComponent(
    jsonEncode(buildCrowdsourcedConfigPayload(app)),
  );
  return '$crowdsourcedConfigRedirectBase'
      '$crowdsourcedConfigLegacyScheme://app/$encodedPayload';
}
