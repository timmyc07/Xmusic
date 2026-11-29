import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:smtc_windows/smtc_windows.dart';

typedef RowData = Map<String, dynamic>;

const xmusicUserAgent = 'Xmusic/0.1 (https://github.com/timmyc07/Xmusic)';

class Playback {
  static const channel = MethodChannel('xmusic/media');
  AudioPlayer? desktop;
  SMTCWindows? windows;
  List<RowData> queue = [];
  void Function(String)? onError;

  Future<void> init() async {
    if (Platform.isAndroid) return;
    if (Platform.isWindows) JustAudioMediaKit.ensureInitialized();
    final p = desktop = AudioPlayer(
      useProxyForRequestHeaders: Platform.isWindows,
    );
    p.errorStream.listen((e) => onError?.call(e.message ?? e.code.toString()));
    if (Platform.isWindows) {
      await SMTCWindows.initialize();
      windows = SMTCWindows(
        config: const SMTCConfig(
          fastForwardEnabled: false,
          rewindEnabled: false,
          stopEnabled: false,
          nextEnabled: true,
          prevEnabled: true,
          playEnabled: true,
          pauseEnabled: true,
        ),
      );
      windows!.buttonPressStream.listen((event) => command(event.name));
    } else {
      channel.setMethodCallHandler((call) => command(call.method));
    }
    p.currentIndexStream.listen((_) => updateSystem());
    p.playerStateStream.listen((_) => updateSystem());
  }

  void updateSystem() {
    final p = desktop!;
    final i = p.currentIndex;
    if (i == null || i >= queue.length) return;
    final s = queue[i];
    final playing = p.playing && p.processingState != ProcessingState.completed;
    if (Platform.isWindows) {
      windows?.updateMetadata(
        MusicMetadata(title: s['title'], artist: s['artist']),
      );
      windows?.setPlaybackStatus(
        playing ? PlaybackStatus.playing : PlaybackStatus.paused,
      );
    } else {
      channel.invokeMethod('metadata', {
        'title': s['title'],
        'artist': s['artist'],
        'playing': playing,
      });
    }
  }

  Future<void> load(List<RowData> songs, String? token) async {
    if (songs.isEmpty) return;
    if (Platform.isAndroid) {
      await channel.invokeMethod('load', {
        'tracks': songs
            .map(
              (s) => {
                for (final k in ['url', 'title', 'artist', 'id'])
                  k: s[k]?.toString() ?? '',
              },
            )
            .toList(),
        'token': token,
      });
      queue = songs;
      return;
    }
    final p = desktop!;
    queue = songs;
    await p.setAudioSources([
      for (final s in songs)
        AudioSource.uri(
          Uri.parse(s['url']),
          headers: s['source'] == 'Wikimedia Commons'
              ? {'User-Agent': xmusicUserAgent}
              : token == null || s['id'].toString().startsWith('online:')
              ? null
              : {'Authorization': 'Bearer $token'},
        ),
    ]);
    unawaited(p.play());
  }

  Future<void> command(String name, [int? ms]) async {
    if (Platform.isAndroid) {
      await channel.invokeMethod(name, {'ms': ms});
      return;
    }
    final p = desktop!;
    switch (name) {
      case 'play':
        unawaited(p.play());
      case 'pause':
        await p.pause();
      case 'toggle':
        if (p.processingState == ProcessingState.completed) {
          await p.seek(Duration.zero, index: 0);
          unawaited(p.play());
        } else if (p.playing) {
          await p.pause();
        } else {
          unawaited(p.play());
        }
      case 'next':
        await p.seekToNext();
      case 'previous':
        await p.seekToPrevious();
      case 'seek':
        await p.seek(Duration(milliseconds: ms!));
    }
  }

  Future<RowData> status() async {
    if (Platform.isAndroid) {
      return Map<String, dynamic>.from(
        (await channel.invokeMapMethod('status'))!,
      );
    }
    final p = desktop!;
    final i = p.currentIndex;
    return {
      'id': i == null || i >= queue.length ? null : queue[i]['id'],
      'index': i,
      'playing': p.playing,
      'ended': p.processingState == ProcessingState.completed,
      'position': p.position.inMilliseconds,
      'duration': p.duration?.inMilliseconds ?? 0,
    };
  }

  Future<void> dispose() async {
    await desktop?.dispose();
    await windows?.dispose();
  }
}
