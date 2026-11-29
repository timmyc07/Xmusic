import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:file_selector/file_selector.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'online_catalog.dart';
import 'recording_match.dart';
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
        seedColor: const Color(0xff99e6c0),
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xff101113),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: Color(0xff222528),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(14)),
          borderSide: BorderSide.none,
        ),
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
  final catalog = OnlineCatalog();
  List<RowData> results = [];
  bool finding = false, searched = false;
  String? onlineError;
  RowData? pairing;
  String? pairingPlaylist;
  int searchRevision = 0;

  void changeQuery(String value) => setState(() {
    query = value;
    searchRevision++;
    results = [];
    finding = false;
    searched = false;
    onlineError = null;
    page = 0;
    full = false;
  });

  Future<void> findOnline() async {
    final term = query.trim();
    if (term.isEmpty || finding) return;
    final revision = ++searchRevision;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      page = 0;
      full = false;
      finding = true;
      searched = true;
      onlineError = null;
    });
    try {
      final found = await catalog.search(
        term,
        onResults: (rows) {
          if (mounted && revision == searchRevision) {
            setState(() => results = rows);
          }
        },
        onFailure: (reason) {
          if (mounted && revision == searchRevision) {
            setState(() => onlineError = [?onlineError, reason].join('\n'));
          }
        },
      );
      if (mounted && revision == searchRevision) {
        setState(() => results = found);
      }
    } catch (e) {
      if (mounted && revision == searchRevision) {
        setState(() => onlineError = e.toString());
      }
    } finally {
      if (mounted && revision == searchRevision) {
        setState(() => finding = false);
      }
    }
  }

  final search = TextEditingController();
  final searchFocus = FocusNode();
  bool queueOpen = false;
  static const names = ['曲庫', '歌單', '收藏', '管理'];
  static const icons = [
    Icons.library_music_rounded,
    Icons.queue_music_rounded,
    Icons.favorite_rounded,
    Icons.tune_rounded,
  ];
  void navigate(int index) => setState(() {
    pairing = null;
    pairingPlaylist = null;
    page = index;
    full = false;
    selected = null;
  });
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
        setState(() {});
      } else {
        await refresh();
      }
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    player.dispose();
    search.dispose();
    searchFocus.dispose();
    catalog.close();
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
      if (id != null &&
          !id.toString().startsWith('online:') &&
          (changed || ended)) {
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
      if (changed &&
          next['id'] != null &&
          !next['id'].toString().startsWith('online:') &&
          !played.add(next['id'])) {
        await api.request('/feedback', {'song': next['id'], 'event': 'replay'});
      }
    });
    polling = false;
  }

  RowData playableTrack(RowData s) => {
    ...s,
    'url': s['id'].toString().startsWith('online:')
        ? s['url']
        : api.endpoint('/stream', {
            'id': s['id'],
            'quality': saver ? 'mobile' : 'original',
          }).toString(),
  };

  Future<void> enqueue(RowData s) async {
    await player.append(playableTrack(s), api.token);
    await poll();
    notice('已加入播放佇列');
  }

  Future<void> saveSong(RowData song) async {
    if (state.isEmpty) {
      navigate(3);
      notice('請先連接 Xmusic 服務以儲存歌單');
      return;
    }
    final pick = await choose('加入歌單', [
      {'name': '＋ 建立新歌單'},
      ...lists,
    ], field: 'name');
    if (pick == null) return;
    final payload = <String, dynamic>{
      if (song['id'].toString().startsWith('online:'))
        'online': song
      else
        'song': song['id'],
    };
    String name;
    if (pick['id'] == null) {
      final entered = await input('新歌單名稱');
      if (entered == null || entered.trim().isEmpty) return;
      name = entered.trim();
      await mutate('/create', {...payload, 'name': name});
    } else {
      name = pick['name'];
      await mutate('/edit', {
        ...payload,
        'action': 'append',
        'playlist': pick['id'],
      });
    }
    notice('已加入「$name」');
  }

  Future<void> play(List<RowData> items) async {
    if (items.isEmpty) {
      notice('這份歌單還沒有配對到音源');
      return;
    }
    final tracks = items.map(playableTrack).toList();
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

  String time(int ms) =>
      '${ms ~/ 60000}:${(ms ~/ 1000 % 60).toString().padLeft(2, "0")}';

  Future<RowData?> choose(
    String title,
    List<RowData> rows, {
    String field = 'title',
    bool audition = false,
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
                            leading: audition
                                ? IconButton(
                                    icon: const Icon(Icons.play_circle_outline),
                                    tooltip: '試聽這個版本',
                                    onPressed: () => run(() => play([row])),
                                  )
                                : null,
                            subtitle: audition
                                ? Text(
                                    [
                                      row['artist'],
                                      row['source'] ?? '私人曲庫',
                                      if ((row['duration'] ?? 0) > 0)
                                        time((row['duration'] * 1000).toInt()),
                                    ].join(' · '),
                                  )
                                : field == 'title'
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

  bool importing = false;
  String? loginTicket;
  Future<void> importAction(Future<void> Function() action) async {
    if (importing) return;
    setState(() => importing = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => importing = false);
    }
  }

  Future<String?> sourceProvider() async {
    final choice = await choose('選擇來源帳號', [
      {'id': 'spotify', 'name': 'Spotify'},
      {'id': 'youtube', 'name': 'YouTube / YouTube Music'},
    ], field: 'name');
    return choice?['id'];
  }

  Future<void> configureAccount() async {
    final provider = await sourceProvider();
    if (provider == null || !mounted) return;
    final redirect = api.endpoint('/oauth/callback/$provider').toString();
    String id = '', secret = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('設定 ${provider == "spotify" ? "Spotify" : "Google"} 登入'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('將下列回呼網址登記到來源平台的 OAuth 應用程式。'),
              SelectableText(redirect),
              TextField(
                decoration: const InputDecoration(labelText: 'Client ID'),
                onChanged: (v) => id = v,
              ),
              if (provider == 'youtube')
                TextField(
                  decoration: const InputDecoration(
                    labelText: 'Web Client Secret',
                  ),
                  obscureText: true,
                  onChanged: (v) => secret = v,
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('儲存'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await api.request('/admin/account', {
        'provider': provider,
        'id': id,
        'secret': secret,
      });
      notice('來源登入設定已儲存');
    }
  }

  Future<void> accountImport() async {
    final provider = await sourceProvider();
    if (provider == null) return;
    final start = await api.request('/account/login', {
      'provider': provider,
      'redirect': api.endpoint('/oauth/callback/$provider').toString(),
    });
    final String ticket = start['ticket'];
    if (!mounted) return;
    setState(() => loginTicket = ticket);
    try {
      await external(Uri.parse(start['url']));
      notice('請在瀏覽器授權，完成後回到 Xmusic 選歌單');
      while (mounted && loginTicket == ticket) {
        final data = await api.request('/account/lists', {'ticket': ticket});
        if (!mounted || loginTicket != ticket) return;
        if (data['pending'] == true) {
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        setState(() => loginTicket = null);
        final rows = List<RowData>.from(data['lists']);
        if (rows.isEmpty) {
          notice('來源帳號沒有可匯入的歌單');
          return;
        }
        final list = await choose('選擇要匯入的歌單', rows, field: 'name');
        if (list == null) return;
        final result = await api.request('/account/import', {
          'ticket': ticket,
          'id': list['id'],
        });
        await autoMatch(result['id']);
        return;
      }
    } finally {
      if (mounted) setState(() => loginTicket = null);
      await api.request('/account/close', {'ticket': ticket});
    }
  }

  Future<void> autoMatch(String id) async {
    await refresh();
    if (!mounted) return;
    setState(() {
      selected = id;
      page = 1;
    });
    final list = lists.firstWhere((p) => p['id'] == id);
    final pending = <String, RowData>{
      for (final t in list['tracks'])
        if (t['song'] == null &&
            t['online'] == null &&
            t['checked'] != true &&
            (t['candidates'] as List).isEmpty)
          t['key']: Map<String, dynamic>.from(t),
    };
    var count = 0, failed = 0;
    for (final t in pending.values) {
      if (!mounted) return;
      notice('正在配對 ${++count}/${pending.length} · ${t["title"]}');
      var complete = true;
      List<RowData> found;
      try {
        found = await catalog.search(
          t['title'],
          onFailure: (_) => complete = false,
        );
      } catch (_) {
        failed++;
        continue;
      }
      if (!complete) failed++;
      final result = recordingChoices(t, found);
      await api.request('/match/auto', {
        'playlist': id,
        'key': t['key'],
        'selected': complete && result.certain,
        'choices': result.choices,
        'complete': complete,
      });
      if (count == 1 || count % 5 == 0) await refresh();
    }
    await refresh();
    notice(failed > 0 ? '已匯入，$failed 首因音源查詢失敗可重試' : '配對完成');
  }

  Future<void> pastePlaylist() async {
    String name = '', content = '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('貼上歌單'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  decoration: const InputDecoration(labelText: '歌單名稱（貼曲目時必填）'),
                  onChanged: (s) => name = s,
                ),
                const SizedBox(height: 10),
                TextField(
                  minLines: 4,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    labelText: '公開 YouTube 歌單連結，或每行一首歌',
                    hintText: '歌手 - 歌名',
                  ),
                  onChanged: (s) => content = s,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('匯入'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final imported = await api.request('/import/paste', {
      'name': name,
      'content': content,
    });
    await autoMatch(imported['id']);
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
      final result = await api.request('/import', {
        'filename': file.name,
        'content': await file.readAsString(),
      });
      for (final id in result["ids"]) {
        await autoMatch(id);
      }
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
          await saveSong(s);
        } else if (action == 'queue') {
          await enqueue(s);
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
        const PopupMenuItem(value: 'queue', child: Text('加入播放佇列')),
        const PopupMenuItem(value: 'radio', child: Text('從這首歌開電台')),
        const PopupMenuItem(value: 'add', child: Text('加入歌單')),
        PopupMenuItem(
          value: 'dislike',
          child: Text(prefs[s['id']]?['dislike'] == true ? '取消不喜歡' : '不喜歡'),
        ),
      ],
    ),
  );
  void showCredits(RowData song) {
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('來源與授權'),
        content: SelectableText(
          song['attribution'] ??
              '${song["title"]} · ${song["artist"]} · ${song["license"]}',
        ),
        actions: [
          if (song['sourceUrl'] != null)
            TextButton(
              onPressed: () =>
                  run(() => external(Uri.parse(song['sourceUrl']))),
              child: const Text('作品來源'),
            ),
          if (song['licenseUrl'] != null)
            TextButton(
              onPressed: () =>
                  run(() => external(Uri.parse(song['licenseUrl']))),
              child: const Text('授權條款'),
            ),
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('關閉'),
          ),
        ],
      ),
    );
  }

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
    if (!favorites && query.trim().isNotEmpty) {
      return ListView(
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '線上歌曲',
                  style: TextStyle(fontSize: 19, fontWeight: FontWeight.bold),
                ),
              ),
              TextButton.icon(
                onPressed: finding ? null : findOnline,
                icon: const Icon(Icons.search),
                label: const Text('搜尋線上曲庫'),
              ),
            ],
          ),
          if (pairing != null)
            ListTile(
              title: Text('為「${pairing!["title"]}」選擇錄音'),
              trailing: TextButton(
                onPressed: () => setState(() {
                  pairing = null;
                  pairingPlaylist = null;
                }),
                child: const Text('取消配對'),
              ),
            ),
          if (finding) const LinearProgressIndicator(),
          if (onlineError != null) Text(onlineError!),
          if (!finding && searched && results.isEmpty && onlineError == null)
            const ListTile(title: Text('沒有找到可完整播放的歌曲')),
          for (final (i, song) in results.indexed)
            ListTile(
              leading: const Icon(Icons.play_circle_outline),
              title: Text(song['title']),
              subtitle: Text('${song['artist']} · ${song["source"]}'),
              onTap: () => run(() async {
                await player.load(results.sublist(i), null);
                await poll();
              }),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (pairing != null)
                    IconButton(
                      tooltip: '使用這個版本',
                      icon: const Icon(Icons.playlist_add_check),
                      onPressed: () => run(() async {
                        final target = pairing!, list = pairingPlaylist;
                        await mutate('/match/online', {
                          'key': target['key'],
                          'song': song,
                        });
                        if (mounted) {
                          setState(() {
                            pairing = null;
                            pairingPlaylist = null;
                            page = 1;
                            selected = list;
                          });
                        }
                      }),
                    ),
                  PopupMenuButton<String>(
                    tooltip: '歌曲選項',
                    onSelected: (action) => run(() async {
                      if (action == 'queue') await enqueue(song);
                      if (action == 'save') await saveSong(song);
                      if (action == 'info') showCredits(song);
                    }),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'queue', child: Text('加入播放佇列')),
                      PopupMenuItem(value: 'save', child: Text('加入歌單')),
                      PopupMenuItem(value: 'info', child: Text('來源與授權')),
                    ],
                  ),
                ],
              ),
            ),
          if (items.isNotEmpty) ...[
            const Divider(),
            const Text('私人曲庫'),
            for (final item in items) songTile(item),
          ],
        ],
      );
    }
    return Column(
      children: [
        Expanded(
          child: items.isEmpty
              ? Center(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          favorites
                              ? Icons.favorite_border
                              : Icons.album_outlined,
                          size: 48,
                          color: Colors.white38,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          favorites
                              ? '還沒有收藏的歌曲'
                              : query.isEmpty
                              ? '輸入歌名或歌手，搜尋可播放的線上音樂'
                              : '找不到符合的歌曲',
                        ),
                        if (!favorites && query.isEmpty)
                          TextButton(
                            onPressed: () => navigate(3),
                            child: Text(state.isEmpty ? '連接私人服務' : '管理音源'),
                          ),
                      ],
                    ),
                  ),
                )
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
                onPressed: importing
                    ? null
                    : () => run(() => importAction(accountImport)),
                icon: const Icon(Icons.account_circle_outlined),
                label: const Text("從帳號匯入"),
              ),
              if (loginTicket != null)
                TextButton(
                  onPressed: () => setState(() => loginTicket = null),
                  child: const Text("取消登入"),
                ),
              OutlinedButton.icon(
                onPressed: importing
                    ? null
                    : () => run(() => importAction(pastePlaylist)),
                icon: const Icon(Icons.file_upload_outlined),
                label: const Text('貼上歌單'),
              ),
              OutlinedButton(
                onPressed: importing
                    ? null
                    : () => run(() => importAction(importPlaylist)),
                child: const Text('從檔案匯入'),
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
        if (t['online'] != null)
          Map<String, dynamic>.from(t['online'])
        else if (byId[t['song']] != null)
          byId[t['song']]!,
    ];
    final review = tracks
        .where(
          (t) =>
              t['online'] == null &&
              t['song'] == null &&
              (t['candidates'].isNotEmpty ||
                  (t['suggestions'] as List? ?? []).isNotEmpty),
        )
        .length;
    final unchecked = tracks
        .where(
          (t) =>
              t['online'] == null &&
              t['song'] == null &&
              t['checked'] != true &&
              t['candidates'].isEmpty &&
              (t['suggestions'] as List? ?? []).isEmpty,
        )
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
            if (tracks.any(
              (t) =>
                  t['checked'] != true &&
                  t['online'] == null &&
                  t['song'] == null &&
                  t['candidates'].isEmpty,
            ))
              TextButton(
                onPressed: importing
                    ? null
                    : () => run(() => importAction(() => autoMatch(p['id']))),
                child: const Text('繼續配對'),
              ),
            TextButton(
              onPressed: () => run(() => play(ready)),
              child: Text('播放全部（${ready.length} 首）'),
            ),
          ],
        ),
        Text(
          '可播放 ${ready.length} · 待選版本 $review · 缺音源 ${tracks.length - ready.length - review - unchecked} · 待查 $unchecked',
        ),
        Expanded(
          child: ListView.builder(
            itemCount: tracks.length,
            itemBuilder: (_, i) {
              final t = tracks[i];
              final RowData? s = t['online'] ?? byId[t['song']];
              final options = <RowData>[
                for (final key in t['candidates'])
                  if (byId[key] != null) byId[key]!,
                ...List<RowData>.from(t['suggestions'] ?? []),
              ];
              return ListTile(
                title: Text(t['title']),
                subtitle: Text(
                  s == null
                      ? '${options.isNotEmpty
                            ? "點選版本"
                            : t["checked"] == true
                            ? "缺音源"
                            : "待查詢"} · ${t['artist']}'
                      : '${s['artist']} · ${s['title']}',
                ),
                onTap: s != null
                    ? () => run(() => play([s]))
                    : options.isEmpty
                    ? null
                    : () => run(() async {
                        final choice = await choose(
                          '選擇錄音版本',
                          options,
                          audition: true,
                        );
                        if (choice != null) {
                          final online = choice['id'].toString().startsWith(
                            'online:',
                          );
                          await mutate(online ? '/match/online' : '/match', {
                            'key': t['key'],
                            'song': online ? choice : choice['id'],
                          });
                        }
                      }),
                trailing: PopupMenuButton<String>(
                  onSelected: (a) => run(() async {
                    if (a == 'online') {
                      pairing = t;
                      pairingPlaylist = selected;
                      final term = t['title'].toString();
                      search.text = term;
                      changeQuery(term);
                      await findOnline();
                    } else if (a == 'source') {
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
                    const PopupMenuItem(value: 'online', child: Text('搜尋線上版本')),
                    const PopupMenuItem(value: 'match', child: Text('配對私人音源')),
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
        TextButton(
          onPressed: () => run(configureAccount),
          child: const Text('設定來源帳號登入'),
        ),
        TextButton(
          onPressed: () => run(() async {
            String key = "";
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                title: const Text("YouTube Data API 金鑰"),
                content: TextField(
                  obscureText: true,
                  onChanged: (s) => key = s,
                  decoration: const InputDecoration(
                    labelText: "用於匯入公開 YouTube 歌單",
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text("取消"),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text("儲存"),
                  ),
                ],
              ),
            );
            if (ok == true) {
              await api.request("/admin/youtube-key", {"key": key});
              notice("已儲存 YouTube 匯入金鑰");
            }
          }),
          child: const Text("設定 YouTube 歌單匯入金鑰"),
        ),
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
    final song = player.queue.where((s) => s['id'] == status['id']).firstOrNull;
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
                for (final (i, s) in player.queue.indexed)
                  ListTile(
                    selected: status["index"] == i,
                    onTap: () => run(() async {
                      await player.jump(i);
                      await poll();
                    }),
                    title: Text(s['title']),
                    subtitle: Text(s['artist'] ?? ''),
                  ),
              ],
            ),
          ),
        ],
      );
    }
    if (MediaQuery.sizeOf(context).width >= 760) {
      return Row(
        children: [
          Expanded(
            child: ListTile(
              leading: const Icon(Icons.album_rounded, size: 36),
              title: Text(
                song?['title'] ?? '尚未播放',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: Text(song?['artist'] ?? '播放佇列'),
              onTap: () => setState(() => full = true),
            ),
          ),
          Expanded(
            flex: 2,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                buttons,
                Row(
                  children: [
                    Text(time(pos)),
                    Expanded(
                      child: Slider(
                        value: pos.clamp(0, duration).toDouble(),
                        max: duration > 0 ? duration.toDouble() : 1,
                        onChanged: duration > 0
                            ? (v) =>
                                  run(() => player.command('seek', v.toInt()))
                            : null,
                      ),
                    ),
                    Text(time(duration)),
                  ],
                ),
              ],
            ),
          ),
          const Spacer(),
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

  Widget sidebar() => SizedBox(
    width: 196,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 18, 8, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 0, 28),
            child: Row(
              children: [
                Icon(Icons.graphic_eq_rounded, color: Color(0xff99e6c0)),
                SizedBox(width: 8),
                Text(
                  'Xmusic',
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -1,
                  ),
                ),
              ],
            ),
          ),
          for (int i = 0; i < 4; i++)
            ListTile(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              selectedTileColor: const Color(0xff26352e),
              selected: page == i,
              leading: Icon(icons[i]),
              title: Text(names[i]),
              onTap: () => navigate(i),
            ),
          const Divider(height: 32),
          const Padding(
            padding: EdgeInsets.only(left: 14),
            child: Text('我的歌單', style: TextStyle(color: Colors.white60)),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final p in lists)
                  ListTile(
                    leading: const Icon(Icons.queue_music, size: 18),
                    dense: true,
                    title: Text(
                      p['name'],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => setState(() {
                      page = 1;
                      selected = p['id'];
                      full = false;
                    }),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  Widget queuePanel() => SizedBox(
    width: 256,
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '播放佇列',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ),
              IconButton(
                tooltip: '關閉佇列',
                onPressed: () => setState(() => queueOpen = false),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Expanded(
            child: player.queue.isEmpty
                ? const Center(child: Text('佇列是空的'))
                : ListView.builder(
                    itemCount: player.queue.length,
                    itemBuilder: (_, i) {
                      final t = player.queue[i];
                      return ListTile(
                        onTap: () => run(() async {
                          await player.jump(i);
                          await poll();
                        }),
                        leading: Icon(
                          status['index'] == i
                              ? Icons.graphic_eq
                              : Icons.music_note,
                        ),
                        title: Text(t['title']),
                        subtitle: Text(t['artist'] ?? ''),
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
  );
  Widget browseHeader() {
    final subtitle = switch (page) {
      0 => '${songs.length} 首歌曲',
      1 => '${lists.length} 份歌單',
      2 => '${songs.where((s) => prefs[s["id"]]?["like"] == true).length} 首收藏',
      _ => '服務連線與播放音質',
    };
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            page == 2 ? const Color(0xff45355c) : const Color(0xff27453c),
            const Color(0xff191e20),
          ],
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  names[page],
                  style: const TextStyle(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(subtitle, style: const TextStyle(color: Colors.white70)),
              ],
            ),
          ),
          Icon(icons[page], size: 42, color: Colors.white38),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width, wide = width >= 760;
    final showQueue = wide && queueOpen && width >= 1040;
    final content = switch (page) {
      0 => library(false),
      1 => playlists(),
      2 => library(true),
      _ => admin(),
    };
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  if (wide) sidebar(),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.fromLTRB(wide ? 12 : 16, 10, 16, 4),
                      child: Column(
                        children: [
                          Row(
                            children: [
                              if (full)
                                IconButton(
                                  tooltip: '返回',
                                  onPressed: () => setState(() => full = false),
                                  icon: const Icon(Icons.expand_more),
                                ),
                              Expanded(
                                child: TextField(
                                  controller: search,
                                  focusNode: searchFocus,
                                  textInputAction: TextInputAction.search,
                                  onChanged: changeQuery,
                                  onSubmitted: (_) => findOnline(),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: '搜尋線上歌曲或歌手',
                                    prefixIcon: const Icon(Icons.search),
                                    suffixIcon: query.isEmpty
                                        ? null
                                        : IconButton(
                                            tooltip: '清除搜尋',
                                            icon: const Icon(Icons.close),
                                            onPressed: () {
                                              search.clear();
                                              changeQuery('');
                                            },
                                          ),
                                  ),
                                ),
                              ),
                              if (api.base.isNotEmpty)
                                IconButton(
                                  tooltip: '重新整理',
                                  onPressed: () => run(refresh),
                                  icon: const Icon(Icons.refresh),
                                ),
                            ],
                          ),
                          if (message.isNotEmpty)
                            ListTile(
                              title: Text(
                                message,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: IconButton(
                                icon: const Icon(Icons.close),
                                onPressed: () => notice(''),
                              ),
                            ),
                          const SizedBox(height: 12),
                          if (!full &&
                              MediaQuery.sizeOf(context).height > 480) ...[
                            browseHeader(),
                            const SizedBox(height: 12),
                          ],
                          Expanded(
                            child: full ? controls(large: true) : content,
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (showQueue && !full) queuePanel(),
                ],
              ),
            ),
            if (!full)
              ColoredBox(
                color: const Color(0xff1d2022),
                child: Row(
                  children: [
                    Expanded(child: controls()),
                    if (wide)
                      IconButton(
                        tooltip: '播放佇列',
                        isSelected: showQueue,
                        onPressed: () => setState(() {
                          if (width >= 1040) {
                            queueOpen = !queueOpen;
                          } else {
                            full = true;
                          }
                        }),
                        icon: const Icon(Icons.queue_music),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: wide || full
          ? null
          : NavigationBar(
              selectedIndex: page,
              onDestinationSelected: navigate,
              destinations: [
                for (int i = 0; i < 4; i++)
                  NavigationDestination(icon: Icon(icons[i]), label: names[i]),
              ],
            ),
    );
  }
}
