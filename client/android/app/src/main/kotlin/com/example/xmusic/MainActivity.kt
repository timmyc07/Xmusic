package com.example.xmusic

import android.content.ComponentName
import androidx.core.content.ContextCompat
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
class MainActivity : FlutterActivity() {
    private var controller: MediaController? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "xmusic/media")
        val future = MediaController.Builder(this, SessionToken(this, ComponentName(this, PlaybackService::class.java))).buildAsync()
        val executor = ContextCompat.getMainExecutor(this)
        future.addListener({
            if (isDestroyed) { MediaController.releaseFuture(future); return@addListener }
            controller = runCatching { future.get() }.getOrNull()
        }, executor)
        channel.setMethodCallHandler { call, result ->
            future.addListener({
                try {
                    val p = future.get()
                    when(call.method) {
                        "load", "append" -> {
                            val token = call.argument<String>("token")

                            val tracks = call.argument<List<Map<String,String>>>("tracks")!!
                            val headers = if (token == null) emptyMap() else tracks
                                .filterNot { it.getValue("id").startsWith("online:") }
                                .associate { it.getValue("url") to "Bearer $token" }
                            val items = tracks.map { t -> MediaItem.Builder().setUri(t.getValue("url")).setMediaId(t.getValue("id"))
                                .setMediaMetadata(MediaMetadata.Builder().setTitle(t["title"]).setArtist(t["artist"]).build()).build() }
                            if (call.method == "append") {
                                PlaybackService.authorization = PlaybackService.authorization + headers
                                p.addMediaItems(items)
                            } else {
                                PlaybackService.authorization = headers
                                p.setMediaItems(items)
                                p.prepare(); p.play()
                            }
                        }
                        "jump" -> { p.seekToDefaultPosition(call.argument<Int>("index")!!); p.play() }
                        "toggle" -> when {
                            p.playbackState == Player.STATE_ENDED -> { p.seekToDefaultPosition(0); p.play() }
                            p.playWhenReady -> p.pause()
                            else -> p.play()
                        }
                        "next" -> if (p.hasNextMediaItem()) p.seekToNextMediaItem()
                        "previous" -> p.seekToPrevious()
                        "seek" -> p.seekTo(call.argument<Number>("ms")!!.toLong())
                        "status" -> {
                            result.success(mapOf("id" to p.currentMediaItem?.mediaId, "index" to p.currentMediaItemIndex,
                                "playing" to p.playWhenReady, "position" to p.currentPosition, "duration" to p.duration.coerceAtLeast(0),
                                "ended" to (p.playbackState == Player.STATE_ENDED), "error" to p.playerError?.errorCodeName))
                            return@addListener
                        }
                        else -> { result.notImplemented(); return@addListener }
                    }
                    result.success(null)
                } catch (e: Exception) { result.error("playback",e.message,null) }
            },executor)
        }
    }
    override fun onDestroy() { controller?.release(); super.onDestroy() }
}
