import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/ipa/altstore_registry.dart';

void main() {
  setUp(() => AltStoreRegistry.instance.clear());
  tearDown(() => AltStoreRegistry.instance.clear());

  test('adds, deduplicates and normalizes repo URLs', () {
    final registry = AltStoreRegistry.instance;
    expect(registry.add('https://example.com/app.json'), isTrue);
    expect(registry.add('https://example.com/app.json'), isFalse);
    expect(
      registry.add('altstore://source/https://example.com/app.json'),
      isFalse,
    );
    expect(registry.repoUrls, ['https://example.com/app.json']);
  });

  test('matches URLs by host and path', () {
    final registry = AltStoreRegistry.instance;
    registry.add('https://example.com/app.json');
    expect(registry.findForUrl('https://example.com/app.json'), isNotNull);
    expect(
      registry.findForUrl('https://example.com/app.json#fragment'),
      isNotNull,
    );
    expect(registry.findForUrl('https://example.com/other.json'), isNull);
    expect(registry.findForUrl('https://other.example/app.json'), isNull);
  });

  test('resolves override source identifiers', () {
    final registry = AltStoreRegistry.instance;
    registry.add('https://example.com/app.json');
    final source = registry.sourceForIdentifier(
      'AltStoreSource:https://example.com/app.json',
    );
    expect(source, isNotNull);
    expect(
      source!.sourceIdentifier,
      'AltStoreSource:https://example.com/app.json',
    );
    expect(registry.sourceForIdentifier('GitHub'), isNull);
    expect(registry.sourceForIdentifier('AltStoreSource:not a url'), isNull);
  });

  test('replaceAll and remove work', () {
    final registry = AltStoreRegistry.instance;
    registry.replaceAll([
      'https://example.com/app.json',
      'bad url',
      'https://two.example/app.json',
    ]);
    expect(registry.repoUrls, [
      'https://example.com/app.json',
      'https://two.example/app.json',
    ]);
    expect(registry.remove('https://example.com/app.json'), isTrue);
    expect(registry.repoUrls, ['https://two.example/app.json']);
    expect(registry.remove('https://example.com/app.json'), isFalse);
  });
}
