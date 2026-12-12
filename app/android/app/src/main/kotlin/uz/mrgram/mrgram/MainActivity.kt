package uz.mrgram.mrgram

import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var volume: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        volume = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mrgram/volume")
    }

    // Ovoz (+) tugmasi bosilganda videolarning ovozi yoqiladi; tizim ovozi odatdagidek o'zgaradi
    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN && event.repeatCount == 0) {
            when (event.keyCode) {
                KeyEvent.KEYCODE_VOLUME_UP -> volume?.invokeMethod("up", null)
                KeyEvent.KEYCODE_VOLUME_DOWN -> volume?.invokeMethod("down", null)
            }
        }
        return super.dispatchKeyEvent(event)
    }
}
