import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/social/social_feed_models.dart';

class SocialFeedStore {
  SocialFeedStore(this.directory, {this.fileName = 'nexus_social_feeds.json'});

  final Directory directory;
  final String fileName;

  File get _file => File('${directory.path}${Platform.pathSeparator}$fileName');

  Future<SocialFeedState> load() async {
    final file = _file;
    try {
      if (!await file.exists()) return SocialFeedState.defaults();
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        throw const FormatException('Social feed store root must be an object');
      }
      return SocialFeedState.fromJson(Map<String, dynamic>.from(decoded));
    } catch (e) {
      AppLogger.warn('Could not read social feed store: $e');
      return SocialFeedState.defaults();
    }
  }

  Future<void> save(SocialFeedState state) async {
    await directory.create(recursive: true);
    final file = _file;
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(state.toJson()), flush: true);
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }
}
