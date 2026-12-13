package uz.mrgram.mrgram

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.RemoteInput
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

/**
 * Bildirishnomadagi tugmalar: "O'qilgan qilib belgilash" va "Javob yozish".
 * Ilovani ochmasdan, xabar kelgan akkaunt nomidan serverga yuboriladi.
 */
class ActionReceiver : BroadcastReceiver() {
    companion object {
        const val ACTION_READ = "uz.mrgram.NOTIF_READ"
        const val ACTION_REPLY = "uz.mrgram.NOTIF_REPLY"
        const val EXTRA_TAG = "tag"
        const val KEY_TEXT = "mrgram_reply_text"

        private fun device(ctx: Context): String {
            val v = try {
                if (Build.VERSION.SDK_INT >= 33) {
                    ctx.packageManager.getPackageInfo(ctx.packageName, android.content.pm.PackageManager.PackageInfoFlags.of(0)).versionName
                } else {
                    @Suppress("DEPRECATION")
                    ctx.packageManager.getPackageInfo(ctx.packageName, 0).versionName
                }
            } catch (_: Exception) {
                null
            }
            // faqat ASCII (sarlavhada boshqa belgi bo'lmasin)
            return (if (v.isNullOrEmpty()) "Android" else "Android - mrgram $v").replace(Regex("[^\\x20-\\x7E]"), "")
        }

        /** true — server qabul qildi */
        fun post(ctx: Context, url: String, token: String, body: String): Boolean {
            val c = URL(url).openConnection() as HttpURLConnection
            return try {
                c.requestMethod = "POST"
                c.connectTimeout = 15000
                c.readTimeout = 20000
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/json")
                c.setRequestProperty("Authorization", "Bearer $token")
                c.setRequestProperty("X-Mrgram-Device", device(ctx))
                c.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                c.responseCode in 200..299
            } finally {
                c.disconnect()
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        val ctx = context.applicationContext
        val tag = intent.getStringExtra(EXTRA_TAG) ?: return
        val d = PushStore.data(ctx, tag)
        val conv = d?.get("conv").orEmpty()
        val uid = d?.get("uid").orEmpty()
        val token = PushStore.token(ctx, uid)
        val base = PushStore.base(ctx)
        when (intent.action) {
            ACTION_READ -> {
                // darhol yopiladi, server keyin xabardor qilinadi
                PushService.cancel(ctx, tag)
                if (conv.isEmpty() || token == null || base.isEmpty()) return
                val pending = goAsync()
                Thread {
                    try {
                        // vaqtinchalik tarmoq xatosida bir marta qayta urinadi
                        if (!runCatching { post(ctx, "$base/api/dm/$conv/read", token, "{}") }.getOrDefault(false)) {
                            Thread.sleep(2000)
                            runCatching { post(ctx, "$base/api/dm/$conv/read", token, "{}") }
                        }
                    } finally {
                        pending.finish()
                    }
                }.start()
            }
            ACTION_REPLY -> {
                val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(KEY_TEXT)?.toString()?.trim().orEmpty()
                if (text.isEmpty() || conv.isEmpty() || token == null || base.isEmpty()) {
                    // javob yuborib bo'lmaydi — bildirishnoma qayta chiziladi (aylanuvchi belgi qolmasin)
                    if (text.isNotEmpty()) PushService.afterReply(ctx, tag, text, ok = false)
                    return
                }
                val pending = goAsync()
                Thread {
                    try {
                        val body = JSONObject().put("kind", "text").put("text", text).toString()
                        val ok = runCatching { post(ctx, "$base/api/dm/$conv/messages", token, body) }.getOrDefault(false)
                        PushService.afterReply(ctx, tag, text, ok)
                    } catch (_: Exception) {
                    } finally {
                        pending.finish()
                    }
                }.start()
            }
        }
    }
}
