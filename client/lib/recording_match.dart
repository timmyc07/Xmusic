import 'playback.dart';

String _clean(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();
final _version = RegExp(
  r'\s*(?:\(|\[| - )[^)\]]*(?:live|remix|remaster|acoustic|instrumental|cover|version|現場|翻唱)[^)\]]*[)\]]?$',
  caseSensitive: false,
);

({bool certain, List<RowData> choices}) recordingChoices(
  RowData track,
  List<RowData> results,
) {
  final title = _clean(track['title']), artist = _clean(track['artist'] ?? '');
  final base = _clean((track['title'] as String).replaceFirst(_version, ''));
  final choices = <RowData>[];
  for (final song in results) {
    final candidate = _clean(song['title']);
    if (candidate == title ||
        (base.isNotEmpty &&
            base ==
                _clean((song['title'] as String).replaceFirst(_version, '')))) {
      choices.add(song);
    }
  }
  final exact = choices.where((song) {
    final a = track['duration'] as num?, b = song['duration'] as num?;
    return artist.isNotEmpty &&
        artist == _clean(song['artist'] ?? '') &&
        title == _clean(song['title']) &&
        (song['source'] != 'Live Music Archive' ||
            RegExp(
              r'\blive\b|現場',
              caseSensitive: false,
            ).hasMatch(track['title'])) &&
        (a == null || b == null || b == 0 || (a - b).abs() <= 3);
  }).toList();
  return exact.length == 1
      ? (certain: true, choices: exact)
      : (certain: false, choices: choices);
}
