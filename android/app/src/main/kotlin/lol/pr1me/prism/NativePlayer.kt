package lol.pr1me.prism

import android.app.Activity
import android.media.MediaCodecList
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.SurfaceView
import android.view.ViewGroup
import android.widget.FrameLayout
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.TrackSelectionOverride
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.SeekParameters
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * ExoPlayer (Media3) drawing straight onto a SurfaceView that sits BEHIND the Flutter UI, the way
 * a native player app is built. The Flutter surface above is transparent, so the video layer goes
 * to the screen compositor untouched: no platform view, no copies, no Flutter work per video frame.
 *
 * Sound formats the phone has no decoder for (EAC3, AC3, DTS, TrueHD...) are decoded by Jellyfin's
 * FFmpeg audio extension, so those files keep the hardware video path instead of falling to mpv.
 */
@UnstableApi
class NativePlayer(private val activity: Activity, messenger: BinaryMessenger) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    private val main = Handler(Looper.getMainLooper())
    private var player: ExoPlayer? = null
    private var surface: SurfaceView? = null
    private var events: EventChannel.EventSink? = null
    private var cover = false
    private var videoW = 0
    private var videoH = 0
    private var pixelRatio = 1f
    private var dropped = 0L
    private var videoDecoder = ""
    private var audioDecoder = ""

    init {
        MethodChannel(messenger, "prism/exo").setMethodCallHandler(this)
        EventChannel(messenger, "prism/exo/events").setStreamHandler(this)
        // rotation and window changes: keep the picture fitted
        content().addOnLayoutChangeListener { _, _, _, _, _, _, _, _, _ -> layoutSurface() }
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        events = sink
    }

    override fun onCancel(arguments: Any?) {
        events = null
    }

    private fun send(m: Map<String, Any?>) {
        events?.success(m)
    }

    // ------------------------------------------------------------------ position ticker

    private val tick = object : Runnable {
        override fun run() {
            val p = player ?: return
            send(
                mapOf(
                    "t" to "pos",
                    "pos" to p.currentPosition,
                    "dur" to (if (p.duration == C.TIME_UNSET) 0L else p.duration),
                    "buf" to p.bufferedPosition,
                    "dropped" to dropped,
                )
            )
            main.postDelayed(this, 200)
        }
    }

    // ------------------------------------------------------------------ calls from Dart

    override fun onMethodCall(call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "open" -> {
                    open(
                        call.argument<String>("url")!!,
                        call.argument<Map<String, String>>("headers") ?: emptyMap(),
                        (call.argument<Number>("ms") ?: 0).toLong(),
                        (call.argument<Number>("bitrate") ?: 0).toLong(),
                    )
                    result.success(null)
                }
                "play" -> {
                    player?.let {
                        if (it.playbackState == Player.STATE_ENDED) it.seekTo(0)
                        it.play()
                    }
                    result.success(null)
                }
                "pause" -> { player?.pause(); result.success(null) }
                "seek" -> {
                    player?.let {
                        // fast: a keyframe within 2 s will do; decoding on to the exact frame can take
                        // seconds in files with rare keyframes
                        it.setSeekParameters(
                            if (call.argument<Boolean>("fast") == true) SeekParameters(2_000_000, 2_000_000)
                            else SeekParameters.EXACT
                        )
                        it.seekTo((call.argument<Number>("ms") ?: 0).toLong())
                    }
                    result.success(null)
                }
                "rate" -> { player?.setPlaybackSpeed((call.argument<Number>("rate") ?: 1.0).toFloat()); result.success(null) }
                "volume" -> { player?.volume = (call.argument<Number>("v") ?: 1.0).toFloat(); result.success(null) }
                "fit" -> { cover = call.argument<Boolean>("cover") == true; layoutSurface(); result.success(null) }
                "audioTracks" -> result.success(audioTracks())
                "selectAudio" -> { result.success(selectAudio(call.argument<Int>("index") ?: 0)) }
                "position" -> result.success(player?.currentPosition ?: 0L)
                "hardwareVideo" -> result.success(hardwareVideo())
                "release" -> { release(); result.success(null) }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("exo", e.message, null)
        }
    }

    private fun open(url: String, headers: Map<String, String>, startMs: Long, bitrate: Long) {
        release()
        dropped = 0
        videoDecoder = ""
        audioDecoder = ""

        val http = DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15000)
            .setReadTimeoutMs(30000)
            .setDefaultRequestProperties(headers)
        headers["User-Agent"]?.let { http.setUserAgent(it) }

        // ON, not PREFER: the phone's own decoders first, FFmpeg only when it has none.
        val renderers = DefaultRenderersFactory(activity)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
            .setEnableDecoderFallback(true)

        // Keep a little of what already played, so skipping back does not download it again: 15 s,
        // or less for big files (about 30 MB; it comes out of the same memory as the video ahead).
        val backMs = if (bitrate > 0) (30L * 8_000_000_000 / bitrate).coerceIn(0, 15_000).toInt() else 5_000
        val load = DefaultLoadControl.Builder()
            .setBufferDurationsMs(50_000, 50_000, 500, 1_500) // start after 0.5 s of video, not 1 s
            .setBackBuffer(backMs, true)
            .build()

        val p = ExoPlayer.Builder(activity, renderers)
            .setLoadControl(load)
            .setMediaSourceFactory(DefaultMediaSourceFactory(http, PrismExtractors()))
            .setHandleAudioBecomingNoisy(true)
            .build()
        p.videoChangeFrameRateStrategy = C.VIDEO_CHANGE_FRAME_RATE_STRATEGY_ONLY_IF_SEAMLESS
        p.addListener(listener)
        p.addAnalyticsListener(analytics)
        player = p

        val sv = SurfaceView(activity)
        surface = sv
        content().addView(sv, 0, FrameLayout.LayoutParams(1, 1, Gravity.CENTER))
        p.setVideoSurfaceView(sv)

        p.setMediaItem(MediaItem.fromUri(url), startMs)
        p.playWhenReady = false
        p.prepare()
        main.post(tick)
    }

    private fun release() {
        main.removeCallbacks(tick)
        player?.let {
            it.removeListener(listener)
            it.removeAnalyticsListener(analytics)
            it.release()
        }
        player = null
        surface?.let { content().removeView(it) }
        surface = null
        videoW = 0
        videoH = 0
    }

    /** The activity's root layout: the Flutter view is its child, the video goes underneath. */
    private fun content(): ViewGroup = activity.findViewById(android.R.id.content)

    /** Video formats this phone decodes in hardware (MIME types), e.g. video/av01 on newer chips. */
    private fun hardwareVideo(): List<String> {
        val out = HashSet<String>()
        for (info in MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos) {
            if (info.isEncoder) continue
            val hw = if (Build.VERSION.SDK_INT >= 29) info.isHardwareAccelerated
            else !info.name.startsWith("OMX.google.") && !info.name.startsWith("c2.android.")
            if (hw) info.supportedTypes.filter { it.startsWith("video/") }.forEach { out.add(it.lowercase()) }
        }
        return out.toList()
    }

    // ------------------------------------------------------------------ sizing

    private fun layoutSurface() {
        val sv = surface ?: return
        val parent = content()
        val cw = parent.width
        val ch = parent.height
        if (cw == 0 || ch == 0 || videoW == 0 || videoH == 0) return
        val ar = videoW * pixelRatio / videoH
        val w: Int
        val h: Int
        if ((cw.toFloat() / ch > ar) != cover) {
            h = ch
            w = (ch * ar).toInt()
        } else {
            w = cw
            h = (cw / ar).toInt()
        }
        sv.layoutParams = FrameLayout.LayoutParams(w, h, Gravity.CENTER)
    }

    // ------------------------------------------------------------------ tracks

    private fun audioGroups(): List<Tracks.Group> =
        player?.currentTracks?.groups?.filter { it.type == C.TRACK_TYPE_AUDIO } ?: emptyList()

    private fun audioTracks(): List<Map<String, Any?>> = audioGroups().mapIndexed { i, g ->
        val f: Format = g.getTrackFormat(0)
        mapOf(
            "index" to i,
            "lang" to f.language,
            "label" to f.label,
            "codec" to f.sampleMimeType,
            "supported" to g.isTrackSupported(0),
            "selected" to g.isSelected,
        )
    }

    private fun selectAudio(index: Int): Boolean {
        val p = player ?: return false
        val groups = audioGroups()
        if (index !in groups.indices) return false
        p.trackSelectionParameters = p.trackSelectionParameters.buildUpon()
            .setOverrideForType(TrackSelectionOverride(groups[index].mediaTrackGroup, 0))
            .build()
        return true
    }

    // ------------------------------------------------------------------ player events

    private val listener = object : Player.Listener {
        override fun onEvents(player: Player, ev: Player.Events) {
            // the phone's screen timeout would otherwise turn the screen off in the middle of a video
            surface?.keepScreenOn = player.playWhenReady &&
                (player.playbackState == Player.STATE_READY || player.playbackState == Player.STATE_BUFFERING)
            send(
                mapOf(
                    "t" to "state",
                    // what was asked for, like mpv: isPlaying is also false while buffering, which
                    // turned Pause into Play in the middle of a seek
                    "playing" to (player.playWhenReady && player.playbackState != Player.STATE_ENDED),
                    "buffering" to (player.playbackState == Player.STATE_BUFFERING),
                    "completed" to (player.playbackState == Player.STATE_ENDED),
                    "ready" to (player.playbackState == Player.STATE_READY),
                    "dur" to (if (player.duration == C.TIME_UNSET) 0L else player.duration),
                )
            )
        }

        override fun onTracksChanged(tracks: Tracks) {
            send(mapOf("t" to "tracks"))
        }

        override fun onVideoSizeChanged(size: VideoSize) {
            if (size.width == 0 || size.height == 0) return
            videoW = size.width
            videoH = size.height
            pixelRatio = size.pixelWidthHeightRatio
            layoutSurface()
            send(mapOf("t" to "size", "w" to size.width, "h" to size.height))
        }

        override fun onRenderedFirstFrame() {
            send(mapOf("t" to "firstFrame"))
        }

        override fun onPlayerError(error: PlaybackException) {
            send(mapOf("t" to "error", "msg" to "${error.errorCodeName}: ${error.message}"))
        }
    }

    private val analytics = object : AnalyticsListener {
        override fun onDroppedVideoFrames(t: AnalyticsListener.EventTime, count: Int, elapsedMs: Long) {
            dropped += count
        }

        override fun onVideoDecoderInitialized(t: AnalyticsListener.EventTime, name: String, initMs: Long, durMs: Long) {
            videoDecoder = name
            send(mapOf("t" to "decoder", "video" to videoDecoder, "audio" to audioDecoder))
        }

        override fun onAudioDecoderInitialized(t: AnalyticsListener.EventTime, name: String, initMs: Long, durMs: Long) {
            audioDecoder = name
            send(mapOf("t" to "decoder", "video" to videoDecoder, "audio" to audioDecoder))
        }
    }

    fun dispose() {
        release()
    }
}
