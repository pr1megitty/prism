package lol.pr1me.prism

import android.os.Build
import android.view.Display
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Lets the app pick the screen's refresh rate:
 *  - highRefresh: the fastest mode (90/120 Hz) for the interface
 *  - matchFps:    the mode that divides evenly by the video's frame rate (24 fps film -> 24/48/72 Hz)
 * Both only choose among modes with the same resolution, so nothing flickers or rescales.
 */
class MainActivity : FlutterActivity() {
    private val channelName = "prism/display"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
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
