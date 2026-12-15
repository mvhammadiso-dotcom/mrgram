package uz.mrgram.mrgram

import android.Manifest
import android.app.ActivityManager
import android.app.Notification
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
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.LruCache
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person
import androidx.core.app.RemoteInput
import androidx.core.content.ContextCompat
import androidx.core.content.pm.ShortcutInfoCompat
import androidx.core.content.pm.ShortcutManagerCompat
import androidx.core.graphics.drawable.IconCompat
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Push xabarlarini ilovaning o'zi darhol ko'rsatadi (Flutter ishga tushishini kutmasdan).
 *
 * - Telefondagi barcha akkauntlarga keladi; bir nechta akkaunt bo'lsa — qaysi akkauntga kelgani yoziladi.
 * - Chat xabarlari "suhbat" ko'rinishida (yuboruvchi, avatar, bir chatning xabarlari bitta joyda),
 *   "O'qilgan qilib belgilash" va "Javob yozish" tugmalari bilan: javob bildirishnomaning o'zida yoziladi.
 * - Xiaomi HyperOS orolida ko'rinishi uchun "focus" ma'lumotlari qo'shiladi (tizim ruxsat bergan bo'lsa).
 */
class PushService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        super.onMessageReceived(remoteMessage)
        val d = remoteMessage.data
        // eski ko'rinishdagi (notification) xabarlarni FCM o'zi ko'rsatadi
        if (d["mg"] != "1") return
        try {
            handle(applicationContext, d, fromApp = false)
        } catch (_: Exception) {
        }
    }

    companion object {
        const val EXTRA_PAYLOAD = "mrgram_payload"
        const val EXTRA_UID = "mrgram_uid"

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

        private fun isForeground(): Boolean {
            val info = ActivityManager.RunningAppProcessInfo()
            ActivityManager.getMyMemoryState(info)
            return info.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        }

        /**
         * Push'dan yoki ilova ichidagi ulanishdan kelgan bildirishnoma. Ikkalasi ham kelsa — bir marta ko'rsatiladi
         * (qaysi biri tezroq yetsa, o'sha).
         */
        fun handle(ctx: Context, d: Map<String, String>, fromApp: Boolean) {
            val type = d["type"] ?: "activity"
            if (type == "clear") {
                d["tag"]?.let { cancel(ctx, it) }
                return
            }
            val uid = d["uid"] ?: ""
            if (!fromApp && isForeground()) {
                // eski server (akkaunt ko'rsatilmagan): ilova ochiq bo'lsa, uni ilovaning o'zi ko'rsatadi
                if (uid.isEmpty()) return
                // shu akkauntning shu chati ilovada ochiq turibdi
                if (type == "msg" && uid == PushStore.active(ctx) && d["conv"].orEmpty() == PushStore.openChat) return
            }
            val id = if (type == "msg") d["msgId"] else d["nid"]
            val key = id?.takeIf { it.isNotEmpty() }?.let { (if (type == "msg") "m" else "n") + it }
            if (key != null && !PushStore.claim(ctx, "$uid:$key")) return
            show(ctx, d)
        }

        fun cancel(ctx: Context, tag: String) {
            NotificationManagerCompat.from(ctx).cancel(tag, 0)
            LiveUpdate.islandDone(ctx, tag)
            PushStore.dropData(ctx, tag)
        }

        private fun t(lang: String?, uz: String, ru: String, en: String) = when (lang) {
            "ru" -> ru
            "en" -> en
            else -> uz
        }

        private fun openIntent(ctx: Context, payload: String, tag: String, uid: String): PendingIntent {
            val intent = Intent(ctx, MainActivity::class.java).apply {
                action = "uz.mrgram.OPEN.$tag"
                putExtra(EXTRA_PAYLOAD, payload)
                if (uid.isNotEmpty()) putExtra(EXTRA_UID, uid)
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            return PendingIntent.getActivity(ctx, tag.hashCode(), intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }

        // ---------- avatarlar: xotirada va diskda saqlanadi, bildirishnoma ularni kutib qolmaydi ----------

        private val avatars = LruCache<String, Bitmap>(48)

        private fun avatarFile(ctx: Context, url: String): File {
            val h = MessageDigest.getInstance("SHA-1").digest(url.toByteArray()).joinToString("") { "%02x".format(it) }
            return File(File(ctx.cacheDir, "notif_avatars").apply { mkdirs() }, "$h.png")
        }

        private fun cachedAvatar(ctx: Context, url: String?): Bitmap? {
            if (url.isNullOrBlank()) return null
            avatars.get(url)?.let { return it }
            val f = avatarFile(ctx, url)
            if (!f.exists()) return null
            return BitmapFactory.decodeFile(f.path)?.also { avatars.put(url, it) }
        }

        /** Avatar birinchi marta ko'rilsa — ko'pi bilan 1.2 soniya kutiladi, keyin bildirishnoma avatarsiz chiqadi */
        private fun avatar(ctx: Context, url: String?): Bitmap? {
            if (url.isNullOrBlank()) return null
            cachedAvatar(ctx, url)?.let { return it }
            val out = AtomicReference<Bitmap?>()
            val done = CountDownLatch(1)
            Thread {
                try {
                    val b = downloadAvatar(url)
                    if (b != null) {
                        avatars.put(url, b)
                        try {
                            FileOutputStream(avatarFile(ctx, url)).use { b.compress(Bitmap.CompressFormat.PNG, 100, it) }
                            pruneAvatars(ctx)
                        } catch (_: Exception) {
                        }
                    }
                    out.set(b)
                } finally {
                    done.countDown()
                }
            }.start()
            done.await(1200, TimeUnit.MILLISECONDS)
            return out.get()
        }

        private fun pruneAvatars(ctx: Context) {
            val files = File(ctx.cacheDir, "notif_avatars").listFiles() ?: return
            if (files.size <= 300) return
            files.sortedBy { it.lastModified() }.take(files.size - 300).forEach { it.delete() }
        }

        /** Avatarni yuklab, doira shakliga keltiradi */
        private fun downloadAvatar(url: String): Bitmap? = try {
            val c = URL(url).openConnection() as HttpURLConnection
            c.connectTimeout = 6000
            c.readTimeout = 6000
            c.instanceFollowRedirects = true
            val src: Bitmap? = try {
                c.inputStream.use { BitmapFactory.decodeStream(it) }
            } finally {
                c.disconnect()
            }
            if (src == null) {
                null
            } else {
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
            }
        } catch (_: Exception) {
            null
        }

        // ---------- ko'rsatish ----------

        private fun allowed(ctx: Context) = Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(ctx, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

        private fun tagOf(d: Map<String, String>) = d["tag"] ?: d["payload"] ?: "notifications"

        /** Javob/o'qildi tugmalari: chat ma'lum, akkaunt tokeni bor */
        private fun canAct(ctx: Context, d: Map<String, String>) =
            d["type"] == "msg" && d["reply"] == "1" && !d["conv"].isNullOrEmpty() && PushStore.token(ctx, d["uid"]) != null

        /** Bildirishnomadagi "men" — xabar kelgan akkaunt (javoblar shu nomdan ko'rinadi) */
        private fun me(d: Map<String, String>): Person {
            val name = d["account"]?.takeIf { it.isNotBlank() } ?: t(d["lang"], "Siz", "Вы", "You")
            return Person.Builder().setName(name).setKey("me_" + d["uid"].orEmpty()).build()
        }

        private fun sender(d: Map<String, String>, avatar: Bitmap?): Person {
            val name = d["sender"]?.takeIf { it.isNotBlank() } ?: d["title"] ?: "mrgram"
            val b = Person.Builder()
                .setName(name)
                .setKey(d["senderId"]?.takeIf { it.isNotBlank() } ?: name)
            if (avatar != null) b.setIcon(IconCompat.createWithBitmap(avatar))
            return b.build()
        }

        private fun previousStyle(ctx: Context, tag: String): NotificationCompat.MessagingStyle? {
            val nm = ctx.getSystemService(NotificationManager::class.java) ?: return null
            val n = try {
                nm.activeNotifications.firstOrNull { it.tag == tag }?.notification
            } catch (_: Exception) {
                null
            } ?: return null
            return NotificationCompat.MessagingStyle.extractMessagingStyleFromNotification(n)
        }

        fun show(ctx: Context, d: Map<String, String>) {
            if (!allowed(ctx)) return
            ensureChannels(ctx)
            val tag = tagOf(d)
            val avatar = avatar(ctx, d["avatar"])
            if (d["type"] == "msg") {
                // shu chatning oldingi xabarlari saqlanib, yangisi qo'shiladi
                val style = previousStyle(ctx, tag) ?: NotificationCompat.MessagingStyle(me(d))
                val time = d["ts"]?.toLongOrNull() ?: System.currentTimeMillis()
                style.addMessage(d["body"] ?: "", time, sender(d, avatar))
                PushStore.saveData(ctx, tag, d)
                // avval orolga; chiqsa — paneldagi oddiy bildirishnoma ovozsiz (ekran tepasida sakramaydi)
                val island = toIsland(ctx, d, tag, avatar)
                NotificationManagerCompat.from(ctx).notify(tag, 0, build(ctx, d, style, avatar, silent = island))
            } else {
                val island = toIsland(ctx, d, tag, avatar)
                NotificationManagerCompat.from(ctx).notify(tag, 0, build(ctx, d, null, avatar, silent = island))
            }
        }

        /** Orolda: kimdan va nima. Guruhda — "Guruh" sarlavha, "ism: matn" */
        private fun toIsland(ctx: Context, d: Map<String, String>, tag: String, avatar: Bitmap?): Boolean {
            val account = d["account"].orEmpty()
            val multi = (d["multi"] == "1" || PushStore.accountCount(ctx) > 1) && account.isNotBlank()
            val body = d["body"] ?: ""
            val title: String
            val text: String
            val chip: String
            if (d["type"] == "msg") {
                val who = d["sender"]?.takeIf { it.isNotBlank() } ?: d["title"] ?: "mrgram"
                val group = d["group"] == "1"
                val conv = d["convTitle"]?.takeIf { it.isNotBlank() } ?: d["title"] ?: who
                title = if (group) conv else who
                text = if (group) "$who: $body" else body
                chip = (if (group) conv else who).removeSuffix(" ✓")
            } else {
                title = d["title"] ?: "mrgram"
                text = body
                chip = d["sender"]?.takeIf { it.isNotBlank() }?.removeSuffix(" ✓") ?: "mrgram"
            }
            val head = if (multi) "$account • $title" else title
            return LiveUpdate.island(ctx, tag, head, text, chip, avatar, openIntent(ctx, d["payload"] ?: "notifications", tag, d["uid"] ?: ""))
        }

        /** Bildirishnomadan javob yuborildi (yoki yuborilmadi) — suhbatga qo'shib, ovozsiz qayta chiziladi */
        fun afterReply(ctx: Context, tag: String, text: String, ok: Boolean) {
            val d = PushStore.data(ctx, tag) ?: return
            if (!allowed(ctx)) return
            val style = previousStyle(ctx, tag) ?: NotificationCompat.MessagingStyle(me(d))
            val line = if (ok) text else "⚠️ " + t(d["lang"], "Yuborilmadi: ", "Не отправлено: ", "Not sent: ") + text
            style.addMessage(line, System.currentTimeMillis(), null as Person?)
            NotificationManagerCompat.from(ctx).notify(tag, 0, build(ctx, d, style, cachedAvatar(ctx, d["avatar"]), silent = true))
        }

        private fun build(
            ctx: Context,
            d: Map<String, String>,
            style: NotificationCompat.MessagingStyle?,
            avatar: Bitmap?,
            silent: Boolean,
        ): Notification {
            val type = d["type"] ?: "activity"
            val payload = d["payload"] ?: "notifications"
            val tag = tagOf(d)
            val uid = d["uid"] ?: ""
            val lang = d["lang"]
            val title = d["title"] ?: "mrgram"
            val body = d["body"] ?: ""
            val time = d["ts"]?.toLongOrNull() ?: System.currentTimeMillis()

            val b = NotificationCompat.Builder(ctx, if (type == "msg") "messages" else "activity")
                .setSmallIcon(R.drawable.ic_stat_mrgram)
                .setColor(0xFF7A7A80.toInt())
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setContentIntent(openIntent(ctx, payload, tag, uid))
                .setPriority(NotificationCompat.PRIORITY_MAX)
                .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
                .setWhen(time)
                .setShowWhen(true)
            if (silent) b.setSilent(true) else b.setDefaults(NotificationCompat.DEFAULT_ALL)

            // telefonda bir nechta akkaunt — qaysi akkauntga kelgani: "mrgram • akkaunt"
            val account = d["account"].orEmpty()
            val multi = d["multi"] == "1" || PushStore.accountCount(ctx) > 1
            if (multi && account.isNotBlank()) b.setSubText(account)

            if (type == "msg" && style != null) {
                val group = d["group"] == "1"
                val convTitle = d["convTitle"]?.takeIf { it.isNotBlank() } ?: title
                style.setGroupConversation(group)
                style.setConversationTitle(if (group) convTitle else null)
                b.setStyle(style).setCategory(NotificationCompat.CATEGORY_MESSAGE)
                val who = sender(d, avatar)
                val whoName = who.name?.toString() ?: title

                // suhbat yorlig'i — Android buni "suhbat" deb taniydi (Suhbatlar bo'limi, pufakcha, orol)
                val conv = d["conv"]
                if (!conv.isNullOrBlank()) {
                    val id = "chat_" + conv + "_" + uid
                    try {
                        val shortcut = ShortcutInfoCompat.Builder(ctx, id)
                            .setShortLabel(if (group) convTitle else whoName)
                            .setLongLived(true)
                            .setPerson(who)
                            .setIcon(if (avatar != null) IconCompat.createWithBitmap(avatar) else IconCompat.createWithResource(ctx, R.mipmap.ic_launcher))
                            .setIntent(
                                Intent(ctx, MainActivity::class.java)
                                    .setAction(Intent.ACTION_VIEW)
                                    .putExtra(EXTRA_PAYLOAD, payload)
                                    .putExtra(EXTRA_UID, uid),
                            )
                            .build()
                        ShortcutManagerCompat.pushDynamicShortcut(ctx, shortcut)
                        b.setShortcutId(id)
                    } catch (_: Exception) {
                    }
                }

                if (canAct(ctx, d)) addActions(ctx, b, tag, lang)
                val head = if (multi && account.isNotBlank()) "$account • $whoName" else whoName
                focusExtras(ctx, head, body, avatar)?.let { b.addExtras(it) }
            } else {
                b.setStyle(NotificationCompat.BigTextStyle().bigText(body)).setCategory(NotificationCompat.CATEGORY_SOCIAL)
                if (avatar != null) b.setLargeIcon(avatar)
                val head = if (multi && account.isNotBlank()) "$account • $title" else title
                focusExtras(ctx, head, body, avatar)?.let { b.addExtras(it) }
            }
            return b.build()
        }

        /** "O'qilgan qilib belgilash" | "Javob yozish" (javob bildirishnomaning o'zida yoziladi) */
        private fun addActions(ctx: Context, b: NotificationCompat.Builder, tag: String, lang: String?) {
            val read = PendingIntent.getBroadcast(
                ctx,
                "read:$tag".hashCode(),
                Intent(ctx, ActionReceiver::class.java).setAction(ActionReceiver.ACTION_READ).putExtra(ActionReceiver.EXTRA_TAG, tag),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            // javob matni shu intent'ga yoziladi — o'zgaruvchan bo'lishi shart
            val mutable = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
            val reply = PendingIntent.getBroadcast(
                ctx,
                "reply:$tag".hashCode(),
                Intent(ctx, ActionReceiver::class.java).setAction(ActionReceiver.ACTION_REPLY).putExtra(ActionReceiver.EXTRA_TAG, tag),
                PendingIntent.FLAG_UPDATE_CURRENT or mutable,
            )
            val input = RemoteInput.Builder(ActionReceiver.KEY_TEXT)
                .setLabel(t(lang, "Xabar yozing…", "Сообщение…", "Message…"))
                .build()
            b.addAction(
                NotificationCompat.Action.Builder(R.drawable.ic_stat_mrgram, t(lang, "O'qilgan qilib belgilash", "Прочитано", "Mark as read"), read)
                    .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_MARK_AS_READ)
                    .setShowsUserInterface(false)
                    .build(),
            )
            b.addAction(
                NotificationCompat.Action.Builder(R.drawable.ic_stat_mrgram, t(lang, "Javob yozish", "Ответить", "Reply"), reply)
                    .addRemoteInput(input)
                    .setAllowGeneratedReplies(true)
                    .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_REPLY)
                    .setShowsUserInterface(false)
                    .build(),
            )
        }

        /**
         * Xiaomi HyperOS: "focus" bildirishnoma va orol (Super Island) uchun ma'lumot.
         * Tizim ilovaga ruxsat bermagan bo'lsa — e'tiborsiz qoldiriladi, oddiy bildirishnoma chiqadi.
         */
        private fun focusExtras(ctx: Context, title: String, text: String, avatar: Bitmap?): Bundle? {
            if (!Build.MANUFACTURER.equals("Xiaomi", ignoreCase = true)) return null
            val protocol = try {
                Settings.System.getInt(ctx.contentResolver, "notification_focus_protocol", 0)
            } catch (_: Exception) {
                0
            }
            if (protocol < 2) return null
            return try {
                val pic = "miui.focus.pic_avatar"
                val short = if (text.length > 40) text.take(39) + "…" else text
                val picInfo = JSONObject().put("type", 1).put("pic", pic)
                val big = JSONObject()
                    .put("imageTextInfoLeft", JSONObject().put("type", 1).put("picInfo", picInfo).put("textInfo", JSONObject().put("title", title)))
                    .put("imageTextInfoRight", JSONObject().put("type", 2).put("textInfo", JSONObject().put("title", short)))
                val island = JSONObject()
                    .put("islandProperty", 1)
                    .put("islandPriority", 2)
                    .put("bigIslandArea", big)
                    .put("smallIslandArea", JSONObject().put("picInfo", picInfo))
                val chat = JSONObject()
                    .put("type", 1)
                    .put("title", title)
                    .put("content", text)
                    .put("picProfile", pic)
                    .put("appIconPkg", ctx.packageName)
                val param = JSONObject()
                    .put("protocol", protocol.coerceAtMost(3))
                    .put("business", "mrgram_message")
                    .put("ticker", "$title: $short")
                    .put("enableFloat", true)
                    .put("updatable", true)
                    .put("isShowNotification", true)
                    .put("islandFirstFloat", true)
                    .put("chatInfo", chat)
                    .put("param_island", island)
                val icon = if (avatar != null) Icon.createWithBitmap(avatar) else Icon.createWithResource(ctx, R.mipmap.ic_launcher)
                val pics = Bundle()
                pics.putParcelable(pic, icon)
                val extras = Bundle()
                extras.putString("miui.focus.param", JSONObject().put("param_v2", param).toString())
                extras.putBundle("miui.focus.pics", pics)
                extras
            } catch (_: Exception) {
                null
            }
        }
    }
}
