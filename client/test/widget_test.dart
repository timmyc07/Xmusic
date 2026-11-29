import 'package:flutter_test/flutter_test.dart';
import 'package:xmusic/api.dart';

void main() {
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
