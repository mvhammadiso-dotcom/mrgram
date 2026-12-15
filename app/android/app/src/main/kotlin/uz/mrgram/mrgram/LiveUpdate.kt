package uz.mrgram.mrgram

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

/**
 * "Jonli" bildirishnoma: post, reels yoki story yuklanayotganini ko'rsatadi.
 *
 * Android 16+ da bu "Live Update" sifatida so'raladi — tizim uni status bar'dagi kapsulada, Samsung'ning
 * Now Bar'ida va Live Update'ni qo'llaydigan boshqa telefonlarning orolida ko'rsatadi.
 * Android qoidasiga ko'ra Live Update faqat davom etayotgan ish uchun (yuklash kabi): oddiy xabarlar uchun emas.
 * Xiaomi HyperOS'da esa shu ma'lumot "focus" ko'rinishida ham beriladi (tizim ruxsat bergan bo'lsa).
 */
object LiveUpdate {
    private const val CHANNEL = "uploads"
    private const val ID = 77010

    private fun ensureChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(CHANNEL) != null) return
        // ovozsiz, lekin "past" emas — Live Update IMPORTANCE_MIN kanalda ko'rsatilmaydi
        val ch = NotificationChannel(CHANNEL, "Yuklash", NotificationManager.IMPORTANCE_DEFAULT)
        ch.setSound(null, null)
        ch.enableVibration(false)
        ch.setShowBadge(false)
        nm.createNotificationChannel(ch)
    }

    private fun openApp(ctx: Context): PendingIntent = PendingIntent.getActivity(
        ctx,
        ID,
        Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun canNotify(ctx: Context): Boolean = NotificationManagerCompat.from(ctx).areNotificationsEnabled()

    /** Android 16+: foydalanuvchi ilovaga "jonli" bildirishnomalarni ruxsat berganmi (null — bu Android'da yo'q) */
    fun promotedAllowed(ctx: Context): Boolean? {
        if (Build.VERSION.SDK_INT < 36) return null
        return try {
            ctx.getSystemService(NotificationManager::class.java)?.canPostPromotedNotifications()
        } catch (_: Throwable) {
            null
        }
    }

    /**
     * Yuklash davom etmoqda. total <= 0 — necha foiz ekani noma'lum (aylanib turadi).
     * chip — kapsula/orolda ko'rinadigan qisqa matn ("2/5", "45%").
     */
    fun progress(ctx: Context, title: String, text: String, done: Int, total: Int, chip: String?) {
        if (!canNotify(ctx)) return
        ensureChannel(ctx)
        val max = total.coerceAtLeast(0)
        val cur = done.coerceIn(0, if (max == 0) 0 else max)
        val short = chip?.takeIf { it.isNotBlank() } ?: if (max > 0) "$cur/$max" else "…"
        val n = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val b = Notification.Builder(ctx, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_mrgram)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setCategory(Notification.CATEGORY_PROGRESS)
                .setContentIntent(openApp(ctx))
                .setProgress(max, cur, max == 0)
            if (Build.VERSION.SDK_INT >= 36) {
                try {
                    b.setShortCriticalText(short)
                    b.addExtras(Bundle().apply { putBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING, true) })
                } catch (_: Throwable) {
                }
            }
            focusExtras(ctx, title, short)?.let { b.addExtras(it) }
            b.build()
        } else {
            NotificationCompat.Builder(ctx, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_mrgram)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setProgress(max, cur, max == 0)
                .setContentIntent(openApp(ctx))
                .build()
        }
        try {
            NotificationManagerCompat.from(ctx).notify(ID, n)
        } catch (_: SecurityException) {
        }
    }

    /** Tugadi: qisqa "Joylandi" xabari (bir necha soniyadan keyin o'zi yo'qoladi) */
    fun finish(ctx: Context, title: String, text: String) {
        if (!canNotify(ctx)) return
        ensureChannel(ctx)
        val b = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_mrgram)
            .setContentTitle(title)
            .setContentText(text)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setTimeoutAfter(6000)
            .setContentIntent(openApp(ctx))
        try {
            NotificationManagerCompat.from(ctx).notify(ID, b.build())
        } catch (_: SecurityException) {
        }
    }

    fun cancel(ctx: Context) {
        NotificationManagerCompat.from(ctx).cancel(ID)
    }

    // ---------------- xabar va bildirishnomalar orolda ----------------

    private const val ISLAND_CHANNEL = "island"
    private const val ISLAND_TAG = "mrgram_island"

    /** Orolda turish vaqti: keyin o'zi yo'qoladi (bildirishnomaning o'zi panelda qoladi) */
    private const val ISLAND_MS = 20_000L

    /** orolda hozir qaysi bildirishnoma ko'rinyapti (o'qilsa — oroldan ham olinadi) */
    @Volatile
    private var islandFor: String? = null

    /**
     * Android 16+ da va foydalanuvchi "jonli bildirishnomalar"ni o'chirmagan bo'lsa — har yangi xabar va
     * bildirishnoma orolga (Live Update) chiqadi. Aks holda odatdagidek ekran tepasida chiqadi.
     */
    fun islandOn(ctx: Context): Boolean = Build.VERSION.SDK_INT >= 36 && promotedAllowed(ctx) != false && canNotify(ctx)

    private fun ensureIslandChannel(ctx: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
        if (nm.getNotificationChannel(ISLAND_CHANNEL) != null) return
        // ovoz va tebranish bor, lekin ekran tepasida oddiy oynacha bo'lib "sakramaydi" — o'rniga orolda chiqadi
        val ch = NotificationChannel(ISLAND_CHANNEL, "Orol (xabarlar)", NotificationManager.IMPORTANCE_DEFAULT)
        ch.enableVibration(true)
        ch.setShowBadge(false)
        nm.createNotificationChannel(ch)
    }

    /**
     * Yangi xabar/bildirishnoma orolda. true — chiqdi (unda oddiy bildirishnoma ovozsiz qo'yiladi).
     * forTag — panelda turgan asl bildirishnoma (u o'qilsa yoki o'chirilsa, orol ham yopiladi).
     */
    fun island(ctx: Context, forTag: String, title: String, text: String, chip: String, avatar: Bitmap?, open: PendingIntent): Boolean {
        if (!islandOn(ctx)) return false
        return try {
            ensureIslandChannel(ctx)
            val b = Notification.Builder(ctx, ISLAND_CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_mrgram)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setOngoing(true)
                .setAutoCancel(true)
                .setWhen(System.currentTimeMillis())
                .setShowWhen(true)
                .setTimeoutAfter(ISLAND_MS)
                .setContentIntent(open)
            if (avatar != null) b.setLargeIcon(Icon.createWithBitmap(avatar))
            if (Build.VERSION.SDK_INT >= 36) {
                b.setShortCriticalText(chip.take(12))
                b.addExtras(Bundle().apply { putBoolean(Notification.EXTRA_REQUEST_PROMOTED_ONGOING, true) })
            }
            focusExtras(ctx, title, text.take(40))?.let { b.addExtras(it) }
            NotificationManagerCompat.from(ctx).notify(ISLAND_TAG, 1, b.build())
            islandFor = forTag
            true
        } catch (_: Throwable) {
            false
        }
    }

    /** Asl bildirishnoma o'qildi/o'chirildi — orolda shu turgan bo'lsa, yopiladi */
    fun islandDone(ctx: Context, forTag: String) {
        if (islandFor != forTag) return
        islandFor = null
        NotificationManagerCompat.from(ctx).cancel(ISLAND_TAG, 1)
    }

    /** Xiaomi HyperOS: jarayon "focus"/orolda (tizim ruxsat bergan bo'lsa); aks holda e'tiborsiz qoladi */
    private fun focusExtras(ctx: Context, title: String, short: String): Bundle? {
        if (!Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true)) return null
        val protocol = try {
            android.provider.Settings.System.getInt(ctx.contentResolver, "notification_focus_protocol", 0)
        } catch (_: Exception) {
            0
        }
        if (protocol < 2) return null
        return try {
            val text = org.json.JSONObject().put("title", title)
            val island = org.json.JSONObject()
                .put("islandProperty", 1)
                .put("bigIslandArea", org.json.JSONObject()
                    .put("imageTextInfoLeft", org.json.JSONObject().put("type", 1).put("textInfo", text))
                    .put("imageTextInfoRight", org.json.JSONObject().put("type", 2).put("textInfo", org.json.JSONObject().put("title", short))))
                .put("smallIslandArea", org.json.JSONObject().put("textInfo", org.json.JSONObject().put("title", short)))
            val param = org.json.JSONObject()
                .put("protocol", protocol.coerceAtMost(3))
                .put("business", "mrgram_upload")
                .put("ticker", "$title $short")
                .put("updatable", true)
                .put("enableFloat", false)
                .put("baseInfo", org.json.JSONObject().put("type", 1).put("title", title).put("content", short))
                .put("param_island", island)
            Bundle().apply { putString("miui.focus.param", org.json.JSONObject().put("param_v2", param).toString()) }
        } catch (_: Exception) {
            null
        }
    }
}
