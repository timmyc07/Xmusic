import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'playback.dart';

/// Search the music catalog, then check each full-track URL before offering it.
class OnlineCatalog {
  final client = HttpClient()
    ..userAgent = xmusicUserAgent
    ..connectionTimeout = const Duration(seconds: 6);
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

  Future<Map<String, dynamic>> json(Uri uri) async {
    final req = await client.getUrl(uri);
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
    return jsonDecode(
      await utf8.decoder.bind(res).join().timeout(const Duration(seconds: 12)),
    ) as Map<String, dynamic>;
  }

  Future<List<RowData>> jamendo(String term) async {
    final data = await json(searchUri(term));
    return (data['results'] as List)
        .cast<RowData>()
        .map(track)
        .whereType<RowData>()
        .toList();
  }

  Future<List<RowData>> commons(String term) async {
    final data = await json(
      Uri.https('commons.wikimedia.org', '/w/api.php', {
        'action': 'query',
        'generator': 'search',
        'gsrsearch': 'filetype:audio $term',
        'gsrnamespace': '6',
        'gsrlimit': '12',
        'prop': 'videoinfo',
        'viprop': 'url|derivatives|extmetadata',
        'viextmetadatafilter': 'Artist|LicenseShortName|LicenseUrl',
        'format': 'json',
        'formatversion': '2',
      }),
    );
    if (data['error'] != null) {
      throw HttpException('Wikimedia: ${data["error"]["info"]}');
    }
    final pages =
        (data['query']?['pages'] as List? ?? []).cast<RowData>().toList()
          ..sort((a, b) => (a['index'] as int).compareTo(b['index'] as int));
    final tracks = <RowData>[];
    for (final p in pages) {
      final media = (p['videoinfo'] as List?)?.firstOrNull;
      if (media == null) continue;
      final info = media['extmetadata'];
      final license = info?['LicenseShortName']?['value'];
      if (license == null) continue;
      final mp3 = (media['derivatives'] as List? ?? [])
          .where((d) => d['type'] == 'audio/mpeg')
          .firstOrNull;
      final url = Uri.tryParse(mp3?['src'] ?? media['url'] ?? '');
      if (url == null ||
          url.scheme != 'https' ||
          url.host != 'upload.wikimedia.org' ||
          !url.path.toLowerCase().endsWith('.mp3')) {
        continue;
      }
      final title = (p['title'] as String)
          .replaceFirst('File:', '')
          .replaceFirst(RegExp(r'\.[^.]+$'), '');
      final artist = (info?['Artist']?['value'] as String? ?? '')
          .replaceAll(RegExp('<[^>]*>'), '')
          .replaceAll('&amp;', '&')
          .trim();
      tracks.add({
        'id': 'online:commons:${p["pageid"]}',
        'source': 'Wikimedia Commons',
        'title': title,
        'artist': artist.isEmpty ? 'Wikimedia Commons' : artist,
        'url': url.toString(),
        'license': license,
        'licenseUrl': info?['LicenseUrl']?['value'],
        'sourceUrl': media['descriptionurl'],
      });
    }
    return tracks;
  }

  Future<List<RowData>> archive(String term) async {
    final phrase = term.replaceAll(RegExp(r'["\\]'), ' ').trim();
    if (phrase.isEmpty) return [];
    final data = await json(
      Uri.https('archive.org', '/advancedsearch.php', {
        'q':
            'collection:etree AND format:"VBR MP3" AND NOT access-restricted-item:true AND (title:"$phrase" OR creator:"$phrase" OR description:"$phrase")',
        'fl[]': 'identifier',
        'rows': '3',
        'sort[]': 'downloads desc',
        'output': 'json',
      }),
    );
    final docs = data['response']['docs'] as List;
    final groups = await Future.wait(
      docs.map((doc) async {
        final id = doc['identifier'] as String;
        final record = await json(Uri.https('archive.org', '/metadata/$id'));
        final meta = record['metadata'];
        if (meta == null ||
            meta['access-restricted-item'].toString() == 'true') {
          return <RowData>[];
        }
        final artist =
            (meta['creator'] is List
                    ? (meta['creator'] as List).join(', ')
                    : meta['creator'])
                ?.toString() ??
            'Live Music Archive';
        final artistMatch = artist.toLowerCase().contains(phrase.toLowerCase());
        final tracks = <RowData>[];
        for (final file in record['files'] as List) {
          final name = file['name'] as String;
          final title = file['title']?.toString().trim() ?? '';
          if (!name.toLowerCase().endsWith('.mp3') ||
              title.isEmpty ||
              file['private'].toString() == 'true') {
            continue;
          }
          if (!artistMatch &&
              !title.toLowerCase().contains(phrase.toLowerCase())) {
            continue;
          }
          tracks.add({
            'id': 'online:archive:$id/$name',
            'title': title,
            'artist': artist,
            'source': 'Live Music Archive',
            'url': Uri(
              scheme: 'https',
              host: 'archive.org',
              pathSegments: ['download', id, ...name.split('/')],
            ).toString(),
            'sourceUrl': Uri.https('archive.org', '/details/$id').toString(),
            'license': '演出者授權的現場錄音',
            'attribution':
                '$artist · ${meta["title"]} · Live Music Archive。授權與使用條件見作品來源。',
          });
          if (tracks.length == 4) break;
        }
        return tracks;
      }),
    );
    return groups.expand((g) => g).toList();
  }

  Future<List<RowData>> verified(List<RowData> tracks) async {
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

  Future<List<RowData>> search(
    String term, {
    void Function(List<RowData>)? onResults,
    void Function(String)? onFailure,
  }) async {
    final groups = List.generate(3, (_) => <RowData>[]);
    final sources = {
      'Jamendo': jamendo,
      'Wikimedia Commons': commons,
      'Live Music Archive': archive,
    };
    List<RowData> merge() {
      final merged = <RowData>[], seen = <String>{};
      for (int i = 0; groups.any((g) => g.length > i); i++) {
        for (final g in groups) {
          if (i < g.length && seen.add(g[i]['url'])) merged.add(g[i]);
        }
      }
      return merged;
    }

    final failures = <String>[];
    await Future.wait(
      sources.entries.indexed.map((entry) async {
        final (index, source) = entry;
        try {
          groups[index] = await verified(await source.value(term));
          onResults?.call(merge());
        } catch (e) {
          failures.add(source.key);
          onFailure?.call('${source.key} 查詢失敗：$e');
        }
      }),
    );
    if (failures.length == sources.length) {
      throw const HttpException('所有音源暫時無法連線');
    }
    return merge();
  }

  void close() => client.close(force: true);
}
