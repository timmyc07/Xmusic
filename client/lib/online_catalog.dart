import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'playback.dart';

/// Search the music catalog, then check each full-track URL before offering it.
class OnlineCatalog {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  static Uri searchUri(String query) => Uri.https(
    'api.openverse.org',
    '/v1/audio/',
    {'q': query, 'category': 'music', 'source': 'jamendo', 'page_size': '16'},
  );

  static RowData? track(RowData item) {
    final url = Uri.tryParse(item['url']?.toString() ?? '');
    if (item['source'] != 'jamendo' ||
        item['category'] != 'music' ||
        url == null ||
        url.scheme != 'https' ||
        !url.host.endsWith('.storage.jamendo.com') ||
        url.queryParameters['format'] != 'mp32' ||
        url.queryParameters['trackid'] == null ||
        item['id'] == null ||
        item['title'] == null ||
        item['license'] == null) {
      return null;
    }
    return {
      'id': 'online:${item['id']}',
      'title': item['title'],
      'artist': item['creator'] ?? '未提供演出者',
      'url': url.toString(),
      'duration': ((item['duration'] as num?) ?? 0) ~/ 1000,
      'source': 'Jamendo',
      'license': item['license'],
      'attribution': item['attribution'],
      'sourceUrl': item['foreign_landing_url'],
      'licenseUrl': item['license_url'],
    };
  }

  Future<bool> available(RowData song) async {
    try {
      final req = await client.headUrl(Uri.parse(song['url']));
      final response = await req.close().timeout(const Duration(seconds: 6));
      final audio = response.headers.contentType?.mimeType == 'audio/mpeg';
      await response.drain<void>();
      return response.statusCode == 200 && audio && response.contentLength != 0;
    } on IOException {
      return false;
    } on TimeoutException {
      return false;
    }
  }

  Future<List<RowData>> search(String query) async {
    final req = await client.getUrl(searchUri(query));
    req.headers.set('Accept', 'application/json');
    final res = await req.close().timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException(
        res.statusCode == 429
            ? '線上曲庫查詢額度已用完，請稍後再試。'
            : '線上曲庫連線失敗（HTTP ${res.statusCode}）',
      );
    }
    final data = jsonDecode(await utf8.decoder.bind(res).join());
    final tracks = (data['results'] as List)
        .cast<RowData>()
        .map(track)
        .whereType<RowData>()
        .toList();
    final playable = <RowData>[];
    for (var i = 0; i < tracks.length; i += 4) {
      final batch = tracks.skip(i).take(4).toList();
      final ok = await Future.wait(batch.map(available));
      for (var j = 0; j < batch.length; j++) {
        if (ok[j]) playable.add(batch[j]);
      }
    }
    return playable;
  }

  void close() => client.close(force: true);
}
