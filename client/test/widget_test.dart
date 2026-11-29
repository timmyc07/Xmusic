import 'package:flutter_test/flutter_test.dart';
import 'package:xmusic/api.dart';
import 'package:xmusic/online_music.dart';

void main() {
  test('provider searches preserve a complete song query', () {
    const q = '夜 / live & acoustic #1';
    expect(MusicSource.spotify.search(q).pathSegments, ['search', q, 'tracks']);
    expect(MusicSource.youtube.search(q).queryParameters['search_query'], q);
    expect(MusicSource.soundcloud.search(q).queryParameters['q'], q);
  });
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
