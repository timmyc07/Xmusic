import 'package:flutter_test/flutter_test.dart';
import 'package:xmusic/api.dart';
import 'package:xmusic/online_catalog.dart';
import 'package:xmusic/playback.dart';

class FixtureCatalog extends OnlineCatalog {
  RowData song(String id) => {'id': id, 'url': 'https://example.test/$id'};

  @override
  Future<List<RowData>> jamendo(String term) async => [
    song('a'),
    song('unavailable'),
    song('b'),
  ];

  @override
  Future<List<RowData>> commons(String term) async => [song('c'), song('a')];

  @override
  Future<List<RowData>> archive(String term) async =>
      throw StateError('offline');

  @override
  Future<bool> available(RowData song) async => song['id'] != 'unavailable';
}

void main() {
  test(
    'mixes sources and keeps playable results when a source fails',
    () async {
      final catalog = FixtureCatalog();
      addTearDown(catalog.close);
      final errors = <String>[];
      final songs = await catalog.search('music', onFailure: errors.add);
      expect(songs.map((s) => s['id']), ['a', 'c', 'b']);
      expect(errors.single, contains('Live Music Archive'));
    },
  );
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
