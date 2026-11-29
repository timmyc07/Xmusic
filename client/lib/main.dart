import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:file_selector/file_selector.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'playback.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const Xmusic());
}

class Xmusic extends StatelessWidget {
  const Xmusic({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Xmusic',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xffa8df91),
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    ),
    home: const LibraryPage(),
  );
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  final api = LibraryApi(), player = Playback();
  final host = TextEditingController(),
      secret = TextEditingController(),
      nav = TextEditingController();
  RowData state = {}, status = {};
  List<RowData> get songs => List<RowData>.from(state['songs'] ?? []);
  List<RowData> get lists => List<RowData>.from(state['playlists'] ?? []);
  RowData get prefs => state['feedback'] ?? {};
  Timer? timer;
  int page = 0, bitrate = 128;
  bool syncing = false, saver = false, polling = false, full = false;
  String query = '', message = '';
  String? selected;
  final played = <String>{};
  @override
  void initState() {
    super.initState();
    run(() async {
      await player.init();
      player.onError = notice;
      await api.restore();
      host.text = api.base;
      secret.text = api.token;
      saver = await api.storage.read(key: 'saver') == 'true';
      timer = Timer.periodic(const Duration(seconds: 1), (_) => poll());
      if (api.base.isEmpty) {
        setState(() => page = 3);
      } else {
        await refresh();
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    player.dispose();
    api.client.close();
    for (final c in [host, secret, nav]) {
      c.dispose();
    }
    super.dispose();
  }

  void notice(String s) {
    if (mounted) setState(() => message = s);
  }

  Future<void> run(Future<void> Function() action) async {
    try {
      await action();
    } catch (e) {
      notice(e.toString());
    }
  }

  Future<void> refresh() async {
    final data = await api.request('/state');
    if (!mounted) return;
    setState(() {
      state = data;
      nav.text = data['config']['url'];
      bitrate = data['config']['bitrate'];
      message = '';
    });
  }

  Future<void> mutate(String route, RowData data) async {
    await api.request(route, data);
    await refresh();
  }

  Future<void> poll() async {
    if (polling) return;
    polling = true;
    await run(() async {
      final next = await player.status(), prev = status;
      if (!mounted) return;
      setState(() => status = next);
      if (next['error'] != null && next['error'] != prev['error']) {
        notice(next['error']);
      }
      final changed =
          next['id'] != prev['id'] || next['index'] != prev['index'];
      final ended = next['ended'] == true && prev['ended'] != true;
      final id = prev['id'];
      if (id != null && (changed || ended)) {
        final ms = prev['position'] ?? 0, duration = prev['duration'] ?? 0;
        final event = ended || (duration > 0 && ms >= duration - 2500)
            ? 'complete'
            : ms < 15000
            ? 'skip'
            : null;
        if (event != null) {
          await api.request('/feedback', {'song': id, 'event': event});
        }
      }
      if (changed && next['id'] != null && !played.add(next['id'])) {
        await api.request('/feedback', {'song': next['id'], 'event': 'replay'});
      }
    });
    polling = false;
  }

  Future<void> play(List<RowData> items) async {
    if (items.isEmpty) {
      notice('這份歌單還沒有配對到音源');
      return;
    }
    final tracks = [
      for (final s in items)
        {
          ...s,
          'url': api.endpoint('/stream', {
            'id': s['id'],
            'quality': saver ? 'mobile' : 'original',
          }).toString(),
        },
    ];
    await player.load(tracks, api.token);
    await poll();
  }

  Future<void> external(Uri uri) async {
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      throw Exception('無法開啟連結');
    }
  }

  Future<String?> input(String title) async {
    String value = '';
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(
          autofocus: true,
          onChanged: (v) => value = v,
          onSubmitted: (v) => Navigator.pop(c, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, value),
            child: const Text('建立'),
          ),
        ],
      ),
    );
  }

  Future<RowData?> choose(
    String title,
    List<RowData> rows, {
    String field = 'title',
  }) async {
    String filter = '';
    return showDialog<RowData>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 460,
            height: 380,
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(hintText: '搜尋'),
                  onChanged: (v) => update(() => filter = v.toLowerCase()),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final row in rows)
                        if ('${row[field]} ${row['artist'] ?? ''}'
                            .toLowerCase()
                            .contains(filter))
                          ListTile(
                            title: Text(row[field]),
                            subtitle: field == 'title'
                                ? Text(row['artist'] ?? '')
                                : null,
                            onTap: () => Navigator.pop(c, row),
                          ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> importPlaylist() async {
    final file = await openFile(
      acceptedTypeGroups: [
        const XTypeGroup(
          label: '播放清單',
          extensions: ['json', 'csv'],
          mimeTypes: [
            'application/json',
            'text/csv',
            'text/comma-separated-values',
          ],
          uniformTypeIdentifiers: [
            'public.json',
            'public.comma-separated-values-text',
          ],
        ),
      ],
    );
    if (file != null) {
      await mutate('/import', {
        'filename': file.name,
        'content': await file.readAsString(),
      });
      setState(() => selected = null);
    }
  }

  Widget songTile(RowData s) => ListTile(
    leading: IconButton(
      tooltip: '播放',
      icon: const Icon(Icons.play_arrow),
      onPressed: () => run(() => play([s])),
    ),
    title: Text(s['title']),
    subtitle: Text(s['artist'] ?? ''),
    trailing: PopupMenuButton<String>(
      onSelected: (action) => run(() async {
        final id = s['id'];
        if (action == 'radio') {
          final ids = await api.request('/radio', {'seed': id}) as List;
          final byId = {for (final song in songs) song['id']: song};
          await play([
            s,
            for (final i in ids)
              if (byId[i] != null) byId[i]!,
          ]);
        } else if (action == 'add') {
          final p = await choose('加入歌單', lists, field: 'name');
          if (p != null) {
            await mutate('/edit', {
              'action': 'append',
              'playlist': p['id'],
              'song': id,
            });
          }
        } else {
          await mutate('/feedback', {
            'event': action,
            'song': id,
            'value': prefs[id]?[action] != true,
          });
        }
      }),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'like',
          child: Text(prefs[s['id']]?['like'] == true ? '取消收藏' : '收藏'),
        ),
        const PopupMenuItem(value: 'radio', child: Text('從這首歌開電台')),
        const PopupMenuItem(value: 'add', child: Text('加入歌單')),
        PopupMenuItem(
          value: 'dislike',
          child: Text(prefs[s['id']]?['dislike'] == true ? '取消不喜歡' : '不喜歡'),
        ),
      ],
    ),
  );
  Widget library(bool favorites) {
    final items = songs
        .where(
          (s) =>
              (!favorites || prefs[s['id']]?['like'] == true) &&
              '${s['title']} ${s['artist']}'.toLowerCase().contains(
                query.toLowerCase(),
              ),
        )
        .toList();
    return Column(
      children: [
        TextField(
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: '搜尋歌曲或歌手',
          ),
          onChanged: (v) => setState(() => query = v),
        ),
        if (query.trim().isNotEmpty)
          Wrap(
            spacing: 8,
            children: [
              for (final e in {
                'YouTube': Uri.https('www.youtube.com', '/results', {
                  'search_query': query,
                }),
                'Spotify': Uri.https('open.spotify.com', '/search/$query'),
                'SoundCloud': Uri.https('soundcloud.com', '/search/sounds', {
                  'q': query,
                }),
              }.entries)
                ActionChip(
                  label: Text(e.key),
                  onPressed: () => run(() => external(e.value)),
                ),
            ],
          ),
        Expanded(
          child: items.isEmpty
              ? Center(child: Text(favorites ? '還沒有收藏的歌曲' : '曲庫沒有符合的歌曲'))
              : ListView.builder(
                  itemCount: items.length,
                  itemBuilder: (_, i) => songTile(items[i]),
                ),
        ),
      ],
    );
  }

  Widget playlists() {
    final p = lists.where((p) => p['id'] == selected).firstOrNull;
    if (p == null) {
      return ListView(
        children: [
          Wrap(
            spacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => run(importPlaylist),
                icon: const Icon(Icons.file_upload_outlined),
                label: const Text('匯入歌單'),
              ),
              OutlinedButton(
                onPressed: () => run(() async {
                  final n = await input('歌單名稱');
                  if (n != null) await mutate('/create', {'name': n});
                }),
                child: const Text('建立歌單'),
              ),
            ],
          ),
          for (final item in lists)
            ListTile(
              title: Text(item['name']),
              subtitle: Text('${item['tracks'].length} 首'),
              onTap: () => setState(() => selected = item['id']),
            ),
        ],
      );
    }
    final tracks = List<RowData>.from(p['tracks']);
    final byId = {for (final s in songs) s['id']: s};
    final ready = [
      for (final t in tracks)
        if (byId[t['song']] != null) byId[t['song']]!,
    ];
    final review = tracks
        .where((t) => t['song'] == null && t['candidates'].isNotEmpty)
        .length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            IconButton(
              onPressed: () => setState(() => selected = null),
              icon: const Icon(Icons.arrow_back),
            ),
            Text(p['name']),
            TextButton(
              onPressed: () => run(() => play(ready)),
              child: Text('播放全部（${ready.length} 首）'),
            ),
          ],
        ),
        Text(
          '共 ${tracks.length} 首 · 待確認 $review · 缺音源 ${tracks.length - ready.length - review}',
        ),
        Expanded(
          child: ListView.builder(
            itemCount: tracks.length,
            itemBuilder: (_, i) {
              final t = tracks[i], s = byId[t['song']];
              return ListTile(
                title: Text(t['title']),
                subtitle: Text(
                  s == null
                      ? '待配對 · ${t['artist']}'
                      : '${s['artist']} · ${s['title']}',
                ),
                onTap: s == null ? null : () => run(() => play([s])),
                trailing: PopupMenuButton<String>(
                  onSelected: (a) => run(() async {
                    if (a == 'source') {
                      await external(Uri.parse(t['url']));
                    } else if (a == 'remove') {
                      await mutate('/edit', {
                        'action': 'remove',
                        'playlist': selected,
                        'index': i,
                        'key': t['key'],
                      });
                    } else {
                      final candidates = List<String>.from(t['candidates']);
                      final match = await choose('選擇私人音源', [
                        for (final id in candidates)
                          if (byId[id] != null) byId[id]!,
                        ...songs.where((s) => !candidates.contains(s['id'])),
                      ]);
                      if (match != null) {
                        await mutate('/match', {
                          'key': t['key'],
                          'song': match['id'],
                        });
                      }
                    }
                  }),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'match', child: Text('配對音源')),
                    if (t['url'] != null)
                      const PopupMenuItem(
                        value: 'source',
                        child: Text('前往原平台'),
                      ),
                    const PopupMenuItem(value: 'remove', child: Text('移出歌單')),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget admin() => ListView(
    children: [
      TextField(
        controller: host,
        decoration: const InputDecoration(
          labelText: 'Xmusic 服務網址',
          hintText: 'https://music.example.com',
        ),
      ),
      TextField(
        controller: secret,
        obscureText: true,
        decoration: const InputDecoration(labelText: '私人連線金鑰'),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: FilledButton(
          onPressed: () => run(() async {
            api.base = host.text.trim();
            api.token = secret.text.trim();
            await refresh();
            await api.persist();
            notice('已連線');
          }),
          child: const Text('儲存並連線'),
        ),
      ),
      if (state.isNotEmpty) ...[
        const Divider(),
        TextField(
          controller: nav,
          decoration: const InputDecoration(labelText: 'Navidrome 網址'),
        ),
        DropdownButton<int>(
          value: bitrate,
          items: [
            for (final n in [64, 96, 128, 192])
              DropdownMenuItem(value: n, child: Text('省流音質 · $n kbps')),
          ],
          onChanged: (n) => setState(() => bitrate = n!),
        ),
        SwitchListTile(
          title: const Text('本機使用省流音質'),
          value: saver,
          onChanged: (v) => run(() async {
            await api.storage.write(key: 'saver', value: v.toString());
            setState(() => saver = v);
          }),
        ),
        OutlinedButton(
          onPressed: syncing
              ? null
              : () => run(() async {
                  setState(() => syncing = true);
                  try {
                    await api.request('/admin', {
                      'url': nav.text.trim(),
                      'bitrate': bitrate,
                    });
                    await mutate('/refresh', {});
                    notice('已同步 ${songs.length} 首歌曲');
                  } finally {
                    if (mounted) setState(() => syncing = false);
                  }
                }),
          child: Text(syncing ? '同步中…' : '儲存並掃描曲庫'),
        ),
      ],
    ],
  );
  Widget controls({bool large = false}) {
    final song = songs.where((s) => s['id'] == status['id']).firstOrNull;
    final playing = status['playing'] == true && status['ended'] != true;
    final duration = (status['duration'] ?? 0) as int,
        pos = (status['position'] ?? 0) as int;
    final buttons = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final e in {
          'previous': Icons.skip_previous,
          'toggle': playing ? Icons.pause : Icons.play_arrow,
          'next': Icons.skip_next,
        }.entries)
          IconButton(
            tooltip: {
              'previous': '上一首',
              'toggle': '播放或暫停',
              'next': '下一首',
            }[e.key],
            onPressed: song == null
                ? null
                : () => run(() => player.command(e.key)),
            icon: Icon(e.value),
          ),
      ],
    );
    if (large) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.album, size: 100),
          Text(
            song?['title'] ?? '尚未播放',
            style: Theme.of(context).textTheme.headlineMedium,
          ),
          Text(song?['artist'] ?? ''),
          Slider(
            value: pos.clamp(0, duration).toDouble(),
            max: duration > 0 ? duration.toDouble() : 1,
            onChanged: duration > 0
                ? (v) => run(() => player.command('seek', v.toInt()))
                : null,
          ),
          buttons,
          Expanded(
            child: ListView(
              children: [
                for (final s in player.queue)
                  ListTile(
                    title: Text(s['title']),
                    subtitle: Text(s['artist'] ?? ''),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    return ListTile(
      onTap: () => setState(() => full = true),
      title: Text(
        song?['title'] ?? '尚未播放',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(song?['artist'] ?? '播放佇列'),
      trailing: buttons,
    );
  }

  @override
  Widget build(BuildContext context) {
    const names = ['曲庫', '歌單', '收藏', '管理'],
        icons = [
          Icons.library_music,
          Icons.queue_music,
          Icons.favorite_outline,
          Icons.settings_outlined,
        ];
    final wide = MediaQuery.sizeOf(context).width >= 720;
    return Scaffold(
      appBar: AppBar(
        title: Text(full ? '正在播放' : 'Xmusic  /  ${names[page]}'),
        leading: full
            ? IconButton(
                icon: const Icon(Icons.expand_more),
                onPressed: () => setState(() => full = false),
              )
            : null,
        actions: [
          if (api.base.isNotEmpty)
            IconButton(
              tooltip: '重新整理',
              onPressed: () => run(refresh),
              icon: const Icon(Icons.refresh),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (message.isNotEmpty)
              ListTile(
                title: Text(message),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => notice(''),
                ),
              ),
            Expanded(
              child: full
                  ? controls(large: true)
                  : Row(
                      children: [
                        if (wide)
                          NavigationRail(
                            selectedIndex: page,
                            labelType: NavigationRailLabelType.all,
                            onDestinationSelected: (v) =>
                                setState(() => page = v),
                            destinations: [
                              for (int i = 0; i < 4; i++)
                                NavigationRailDestination(
                                  icon: Icon(icons[i]),
                                  label: Text(names[i]),
                                ),
                            ],
                          ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: switch (page) {
                              0 => library(false),
                              1 => playlists(),
                              2 => library(true),
                              _ => admin(),
                            },
                          ),
                        ),
                      ],
                    ),
            ),
            if (!full) controls(),
          ],
        ),
      ),
      bottomNavigationBar: wide || full
          ? null
          : NavigationBar(
              selectedIndex: page,
              onDestinationSelected: (v) => setState(() => page = v),
              destinations: [
                for (int i = 0; i < 4; i++)
                  NavigationDestination(icon: Icon(icons[i]), label: names[i]),
              ],
            ),
    );
  }
}
