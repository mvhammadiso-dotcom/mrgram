package uz.mrgram.mrgram

import android.Manifest
import android.app.ActivityManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.content.ContextCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService
import java.net.HttpURLConnection
import java.net.URL

/**
 * Push xabarlarini ilovaning o'zi darhol ko'rsatadi (Flutter ishga tushishini kutmasdan).
 * Chat xabarlari — "suhbat" ko'rinishida: yuboruvchi nomi va avatari, bir chatning xabarlari
 * bitta bildirishnomada, suhbat yorlig'i bilan. Shu ko'rinishni Android "Suhbatlar" bo'limi,
 * ekran tepasidagi suzuvchi oyna va telefonlarning "orol"lari (HyperOS, OriginOS va boshqalar) ishlatadi.
 */
class PushService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        super.onMessageReceived(remoteMessage)
        val d = remoteMessage.data
        // eski ko'rinishdagi (notification) xabarlarni FCM o'zi ko'rsatadi
        if (d["mg"] != "1") return
        // ilova ochiq — xabar ilova ichida ko'rsatiladi
        if (isForeground()) return
        try {
            show(applicationContext, d)
        } catch (_: Exception) {
        }
    }

    private fun isForeground(): Boolean {
        val info = ActivityManager.RunningAppProcessInfo()
        ActivityManager.getMyMemoryState(info)
        return info.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
    }

    companion object {
        const val EXTRA_PAYLOAD = "mrgram_payload"

        fun ensureChannels(ctx: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = ctx.getSystemService(NotificationManager::class.java) ?: return
            if (nm.getNotificationChannel("messages") == null) {
                nm.createNotificationChannel(NotificationChannel("messages", "Xabarlar", NotificationManager.IMPORTANCE_HIGH))
            }
            if (nm.getNotificationChannel("activity") == null) {
                nm.createNotificationChannel(NotificationChannel("activity", "Bildirishnomalar", NotificationManager.IMPORTANCE_HIGH))
            }
        }

        private fun openIntent(ctx: Context, payload: String, tag: String): PendingIntent {
            val intent = Intent(ctx, MainActivity::class.java).apply {
                action = "uz.mrgram.OPEN.$tag"
                putExtra(EXTRA_PAYLOAD, payload)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            return PendingIntent.getActivity(ctx, tag.hashCode(), intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }

        /** Avatarni yuklab, doira shakliga keltiradi (4 soniyadan oshsa — avatarsiz) */
        private fun loadAvatar(url: String?): Bitmap? {
            if (url.isNullOrBlank()) return null
            return try {
                val c = URL(url).openConnection() as HttpURLConnection
                c.connectTimeout = 4000
                c.readTimeout = 4000
                c.instanceFollowRedirects = true
                val src = c.inputStream.use { BitmapFactory.decodeStream(it) } ?: return null
                c.disconnect()
                val size = 160
                val side = minOf(src.width, src.height)
                val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(out)
                val paint = Paint(Paint.ANTI_ALIAS_FLAG)
                canvas.drawOval(RectF(0f, 0f, size.toFloat(), size.toFloat()), paint)
                paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
                val sx = (src.width - side) / 2
                val sy = (src.height - side) / 2
                canvas.drawBitmap(src, Rect(sx, sy, sx + side, sy + side), Rect(0, 0, size, size), paint)
                out
            } catch (_: Exception) {
                null
            }
        }

        fun show(ctx: Context, d: Map<String, String>) {
            if (Build.VERSION.SDK_INT >= 33 &&
                ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
            ) return
            ensureChannels(ctx)
            val type = d["type"] ?: "activity"
            val payload = d["payload"] ?: "notifications"
            val tag = d["tag"] ?: payload
            val title = d["title"] ?: "mrgram"
            val body = d["body"] ?: ""
            val avatar = loadAvatar(d["avatar"])
            val time = d["ts"]?.toLongOrNull() ?: System.currentTimeMillis()

            val b = NotificationCompat.Builder(ctx, if (type == "msg") "messages" else "activity")
                .setSmallIcon(R.drawable.ic_stat_mrgram)
                .setColor(0xFF7A7A80.toInt())
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setContentIntent(openIntent(ctx, payload, tag))
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setDefaults(NotificationCompat.DEFAULT_ALL)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setWhen(time)
                .setShowWhen(true)

            if (type == "msg") {
                val group = d["group"] == "1"
                val senderName = d["sender"]?.takeIf { it.isNotBlank() } ?: title
                val sender = Person.Builder()
                    .setName(senderName)
                    .setKey(d["senderId"]?.takeIf { it.isNotBlank() } ?: senderName)
                    .apply { if (avatar != null) setIcon(IconCompat.createWithBitmap(avatar)) }
                    .build()
                val me = Person.Builder().setName("mrgram").setKey("me").build()
                // shu chatning oldingi xabarlari saqlanib, yangisi qo'shiladi
                val nm = ctx.getSystemService(NotificationManager::class.java)
                val previous = nm?.activeNotifications?.firstOrNull { it.tag == tag }?.notification
                val style = previous?.let { NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(it) }
                    ?: NotificationCompat.MessagingStyle(me)
                style.setGroupConversation(group)
                if (group) style.setConversationTitle(d["convTitle"]?.takeIf { it.isNotBlank() } ?: title)
                style.addMessage(body, time, sender)
                b.setStyle(style).setCategory(NotificationCompat.CATEGORY_MESSAGE)

                // suhbat yorlig'i — Android buni "suhbat" deb taniydi (Suhbatlar bo'limi, pufakcha, orol)
                val conv = d["conv"]
                if (!conv.isNullOrBlank()) {
                    val id = "chat_$conv"
                    try {
                        val shortcut = ShortcutInfoCompat.Builder(ctx, id)
                            .setShortLabel(if (group) (d["convTitle"]?.takeIf { it.isNotBlank() } ?: title) else senderName)
                            .setLongLived(true)
                            .setPerson(sender)
                            .setIcon(if (avatar != null) IconCompat.createWithBitmap(avatar) else IconCompat.createWithResource(ctx, R.mipmap.ic_launcher))
                            .setIntent(Intent(ctx, MainActivity::class.java).setAction(Intent.ACTION_VIEW).putExtra(EXTRA_PAYLOAD, payload))
                            .build()
                        ShortcutManagerCompat.pushDynamicShortcut(ctx, shortcut)
                        b.setShortcutId(id)
                    } catch (_: Exception) {
                    }
                }
            } else {
                b.setStyle(NotificationCompat.BigTextStyle().bigText(body)).setCategory(NotificationCompat.CATEGORY_SOCIAL)
                if (avatar != null) b.setLargeIcon(avatar)
            }
            NotificationManagerCompat.from(ctx).notify(tag, 0, b.build())
        }
    }
}
