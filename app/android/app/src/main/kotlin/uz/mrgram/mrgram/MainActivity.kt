package uz.mrgram.mrgram

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var volume: MethodChannel? = null
    private var push: MethodChannel? = null

    /** Bildirishnoma bosilib ilova ochilganda — qaysi ekran ochilishi kerak (chat:ID, notifications) */
    private var pendingPayload: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        pendingPayload = payloadOf(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val p = payloadOf(intent) ?: return
        val ch = push
        if (ch != null) ch.invokeMethod("open", p) else pendingPayload = p
    }

    /** Push bildirishnomasi yoki mrgram havolasi (QR kod, /@username, /p/123) */
    private fun payloadOf(i: Intent?): String? {
        if (i == null) return null
        i.getStringExtra(PushService.EXTRA_PAYLOAD)?.let { return it }
        val data = i.data
        if (i.action == Intent.ACTION_VIEW && data != null && (data.scheme == "https" || data.scheme == "http")) {
            return "link:$data"
        }
        return null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        volume = MethodChannel(messenger, "mrgram/volume")
        push = MethodChannel(messenger, "mrgram/push").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "initial" -> {
                        result.success(pendingPayload)
                        pendingPayload = null
                    }
                    else -> result.notImplemented()
                }
            }
        }
        // bildirishnomalar kechikmasligi uchun telefon sozlamalari (batareya, avtomatik ishga tushish)
        MethodChannel(messenger, "mrgram/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> {
                    val pm = getSystemService(PowerManager::class.java)
                    result.success(
                        mapOf(
                            "manufacturer" to Build.MANUFACTURER.lowercase(),
                            "sdk" to Build.VERSION.SDK_INT,
                            "batteryFree" to (pm?.isIgnoringBatteryOptimizations(packageName) ?: true),
                        ),
                    )
                }
                "battery" -> result.success(requestBattery())
                "autostart" -> result.success(openAutostart())
                "channel" -> result.success(openChannel(call.argument<String>("id") ?: "messages"))
                else -> result.notImplemented()
            }
        }
    }

    private fun tryStart(i: Intent): Boolean = try {
        startActivity(i.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false
    }

    private fun appDetails(): Boolean = tryStart(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))

    /** "Batareyani tejash: cheklovsiz" — fonda push darhol yetib keladi */
    private fun requestBattery(): Boolean {
        val pm = getSystemService(PowerManager::class.java)
        if (pm != null && pm.isIgnoringBatteryOptimizations(packageName)) return true
        return tryStart(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:$packageName"))) ||
            tryStart(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)) ||
            appDetails()
    }

    /** Ishlab chiqaruvchining "avtomatik ishga tushirish" sahifasi (Xiaomi, vivo, OPPO, Huawei...) */
    private fun openAutostart(): Boolean {
        val pages = listOf(
            "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
            "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
            "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.BgStartUpManager",
            "com.coloros.safecenter" to "com.coloros.safecenter.startupapp.StartupAppListActivity",
            "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
            "com.oplus.safecenter" to "com.oplus.safecenter.startupapp.StartupAppListActivity",
            "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            "com.huawei.systemmanager" to "com.huawei.systemmanager.optimize.process.ProtectActivity",
            "com.hihonor.systemmanager" to "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
            "com.transsion.phonemaster" to "com.cyin.himgr.autostart.AutoStartActivity",
            "com.asus.mobilemanager" to "com.asus.mobilemanager.autostart.AutoStartActivity",
            "com.letv.android.letvsafe" to "com.letv.android.letvsafe.AutobootManageActivity",
        )
        for ((pkg, cls) in pages) {
            if (tryStart(Intent().setComponent(ComponentName(pkg, cls)))) return true
        }
        return appDetails()
    }

    /** Bildirishnoma kanali sozlamalari (Xiaomi'da "Suzuvchi bildirishnomalar" shu yerda) */
    private fun openChannel(id: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            PushService.ensureChannels(this)
            val i = Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS)
                .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                .putExtra(Settings.EXTRA_CHANNEL_ID, id)
            if (tryStart(i)) return true
            if (tryStart(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, packageName))) return true
        }
        return appDetails()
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
