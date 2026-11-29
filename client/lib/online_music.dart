import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart';

enum MusicSource {
  youtube('YouTube'),
  spotify('Spotify'),
  soundcloud('SoundCloud');

  const MusicSource(this.label);
  final String label;
  Uri search(String query) => switch (this) {
    MusicSource.youtube => Uri.https('www.youtube.com', '/results', {
      'search_query': query,
    }),
    MusicSource.spotify => Uri(
      scheme: 'https',
      host: 'open.spotify.com',
      pathSegments: ['search', query, 'tracks'],
    ),
    MusicSource.soundcloud => Uri.https('soundcloud.com', '/search/sounds', {
      'q': query,
    }),
  };
}

class OnlineMusicPage extends StatefulWidget {
  const OnlineMusicPage({super.key, required this.source, required this.query});
  final MusicSource source;
  final String query;
  @override
  State<OnlineMusicPage> createState() => _OnlineMusicState();
}

class _OnlineMusicState extends State<OnlineMusicPage> {
  late MusicSource source = widget.source;
  late String query = widget.query;
  late final search = TextEditingController(text: query);
  InAppWebViewController? web;
  WebViewEnvironment? environment;
  bool ready = false, loading = true;
  String? error;
  int generation = 0;
  @override
  void initState() {
    super.initState();
    prepare();
  }

  Future<void> prepare() async {
    try {
      if (Platform.isWindows) {
        final dir = Directory(
          '${Platform.environment["LOCALAPPDATA"]}/Xmusic/WebView',
        );
        await dir.create(recursive: true);
        final created = await WebViewEnvironment.create(
          settings: WebViewEnvironmentSettings(userDataFolder: dir.path),
        );
        if (!mounted) {
          await created.dispose();
          return;
        }
        environment = created;
      }
      if (mounted) setState(() => ready = true);
    } catch (e) {
      if (mounted) setState(() => error = '無法啟動內建播放器：$e');
    }
  }

  void open(MusicSource next) {
    final q = search.text.trim();
    if (q.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      source = next;
      query = q;
      generation++;
      web = null;
      error = null;
      loading = true;
    });
  }

  @override
  void dispose() {
    search.dispose();
    environment?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final revision = generation;
    bool active() => mounted && revision == generation;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          controller: search,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => open(source),
          decoration: const InputDecoration(
            hintText: '搜尋線上音樂',
            prefixIcon: Icon(Icons.search),
          ),
        ),
        actions: [
          IconButton(
            tooltip: '搜尋',
            onPressed: () => open(source),
            icon: const Icon(Icons.arrow_forward),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: '上一個網頁',
                  onPressed: () => web?.goBack(),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final p in MusicSource.values)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 3),
                            child: ChoiceChip(
                              label: Text(p.label),
                              selected: p == source,
                              onSelected: (_) => open(p),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (loading && error == null)
              const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: error != null
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(error!),
                          TextButton(
                            onPressed: () {
                              if (!ready) {
                                setState(() => error = null);
                                prepare();
                              } else {
                                open(source);
                              }
                            },
                            child: const Text('重試'),
                          ),
                        ],
                      ),
                    )
                  : !ready
                  ? const SizedBox.shrink()
                  : InAppWebView(
                      key: ValueKey(generation),
                      webViewEnvironment: environment,
                      initialUrlRequest: URLRequest(
                        url: WebUri(source.search(query).toString()),
                      ),
                      initialSettings: InAppWebViewSettings(
                        allowsInlineMediaPlayback: true,
                        javaScriptBridgeEnabled: false,
                        allowFileAccess: false,
                        allowContentAccess: false,
                        useShouldOverrideUrlLoading: true,
                      ),
                      onWebViewCreated: (c) {
                        if (active()) web = c;
                      },
                      shouldOverrideUrlLoading: (_, navigation) async {
                        final scheme = navigation.request.url?.scheme;
                        return navigation.isForMainFrame && scheme != 'https'
                            ? NavigationActionPolicy.CANCEL
                            : NavigationActionPolicy.ALLOW;
                      },
                      onLoadStart: (_, _) {
                        if (active()) setState(() => loading = true);
                      },
                      onLoadStop: (_, _) {
                        if (active()) setState(() => loading = false);
                      },
                      onReceivedError: (_, req, e) {
                        if (active() &&
                            req.isForMainFrame == true &&
                            e.type != WebResourceErrorType.CANCELLED) {
                          setState(
                            () =>
                                error = '${source.label} 載入失敗：${e.description}',
                          );
                        }
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
