package lol.pr1me.prism

import android.content.Context
import android.content.Intent
import android.media.AudioManager
import android.os.Build
import android.provider.Settings
import android.view.Display
import android.view.WindowManager
import androidx.core.content.FileProvider
import androidx.media3.common.util.UnstableApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.android.TransparencyMode
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Two small bridges to the phone:
 *
 * prism/display  - the screen's refresh rate
 *   highRefresh: the fastest mode (90/120 Hz) for the interface
 *   matchFps:    the mode that divides evenly by the video's frame rate (24 fps film -> 24/48/72 Hz)
 *   Both only choose among modes with the same resolution, so nothing flickers or rescales.
 *
 * prism/device   - volume and brightness for the swipe gestures in the player
 *   and installApk, which opens Android's installer for a downloaded update.
 *   Volume is the media volume. Brightness only changes this app's window.
 */
@UnstableApi
class MainActivity : FlutterActivity() {

    private var nativePlayer: NativePlayer? = null

    // Flutter draws on a transparent surface above the window, so the video SurfaceView that
    // NativePlayer puts underneath shows through wherever the player screen leaves a hole.
    override fun getRenderMode(): RenderMode = RenderMode.surface
    override fun getTransparencyMode(): TransparencyMode = TransparencyMode.transparent

    override fun onDestroy() {
        nativePlayer?.dispose()
        nativePlayer = null
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        nativePlayer = NativePlayer(this, messenger)

        MethodChannel(messenger, "prism/display").setMethodCallHandler { call, result ->
            when (call.method) {
                "highRefresh" -> {
                    runOnUiThread { applyMode(null) }
                    result.success(true)
                }
                "matchFps" -> {
                    val fps = call.argument<Double>("fps") ?: 0.0
                    runOnUiThread { applyMode(fps) }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(messenger, "prism/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "cacheDir" -> result.success(cacheDir.path)
                "installApk" -> {
                    result.success(try {
                        val uri = FileProvider.getUriForFile(this, "$packageName.update", File(call.argument<String>("path")!!))
                        startActivity(
                            Intent(Intent.ACTION_VIEW)
                                .setDataAndType(uri, "application/vnd.android.package-archive")
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        )
                        true
                    } catch (e: Exception) {
                        false
                    })
                }
                "getVolume" -> {
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    val cur = am.getStreamVolume(AudioManager.STREAM_MUSIC)
                    result.success(if (max > 0) cur.toDouble() / max else 0.0)
                }
                "setVolume" -> {
                    val v = call.argument<Double>("value") ?: 0.0
                    val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
                    val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                    am.setStreamVolume(
                        AudioManager.STREAM_MUSIC,
                        (v * max).roundToInt().coerceIn(0, max),
                        0
                    )
                    result.success(true)
                }
                "getBrightness" -> {
                    val b = window.attributes.screenBrightness
                    if (b >= 0f) {
                        result.success(b.toDouble())
                    } else {
                        // -1 means "follow the system setting", so read that one
                        val system = try {
                            Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS) / 255.0
                        } catch (e: Exception) {
                            0.5
                        }
                        result.success(system)
                    }
                }
                "setBrightness" -> {
                    val v = (call.argument<Double>("value") ?: 0.5).toFloat().coerceIn(0.01f, 1f)
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = v
                        window.attributes = lp
                    }
                    result.success(true)
                }
                "resetBrightness" -> {
                    runOnUiThread {
                        val lp = window.attributes
                        lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        window.attributes = lp
                    }
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun applyMode(fps: Double?) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return
        val display = windowManager.defaultDisplay ?: return
        val current = display.mode
        val modes = display.supportedModes.filter {
            it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight
        }
        if (modes.isEmpty()) return
        val pick = if (fps == null || fps <= 0.0) {
            modes.maxByOrNull { it.refreshRate }
        } else {
            bestFor(modes, fps)
        } ?: return
        val params = window.attributes
        params.preferredDisplayModeId = pick.modeId
        window.attributes = params
    }

    private fun bestFor(modes: List<Display.Mode>, fps: Double): Display.Mode? {
        var best: Display.Mode? = null
        var bestErr = Double.MAX_VALUE
        for (m in modes.sortedBy { it.refreshRate }) {
            val n = max(1.0, (m.refreshRate / fps).roundToInt().toDouble())
            val err = abs(m.refreshRate - n * fps) / (n * fps)
            if (err < bestErr - 0.0005) {
                bestErr = err
                best = m
            }
        }
        // no clean multiple on this screen: keep it fast instead
        return if (bestErr < 0.01) best else modes.maxByOrNull { it.refreshRate }
    }
}
