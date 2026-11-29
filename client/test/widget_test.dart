import 'package:flutter_test/flutter_test.dart';
import 'package:xmusic/api.dart';
import 'package:xmusic/online_catalog.dart';

void main() {
  test(
    'search preserves user text and only accepts licensed full MP3 sources',
    () {
      const term = '鋼琴 / live & jazz';
      expect(OnlineCatalog.searchUri(term).queryParameters['q'], term);
      final item = {
        'id': '123',
        'title': 'A',
        'creator': 'B',
        'category': 'music',
        'source': 'jamendo',
        'url': 'https://prod-1.storage.jamendo.com/?trackid=123&format=mp32',
        'license': 'by',
        'duration': 200000,
      };
      expect(OnlineCatalog.track(item)?['duration'], 200);
      expect(
        OnlineCatalog.track({
          ...item,
          'url': 'https://example.com/preview.mp3',
        }),
        isNull,
      );
      expect(OnlineCatalog.track({...item, 'license': null}), isNull);
    },
  );
  test('builds TLS stream URLs and rejects remote plaintext', () {
    final api = LibraryApi()..base = 'https://music.example/home';
    expect(
      api.endpoint('/stream', {'id': 'a&b'}).toString(),
      'https://music.example/home/stream?id=a%26b',
    );
    api.base = 'http://example.com';
    expect(() => api.endpoint('/state'), throwsFormatException);
    api.client.close();
  });
}
