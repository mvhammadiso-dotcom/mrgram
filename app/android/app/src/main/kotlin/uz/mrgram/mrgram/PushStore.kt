package uz.mrgram.mrgram

import android.content.Context
import android.content.SharedPreferences
import org.json.JSONArray
import org.json.JSONObject

/**
 * Bildirishnomalar uchun ilova holati. Flutter yozadi (MainActivity orqali), push xizmati va
 * bildirishnomadagi tugmalar (javob yozish, o'qildi) o'qiydi — ilova yopiq bo'lsa ham.
 *
 * Telefondagi barcha akkauntlar shu yerda: qaysi akkauntga xabar kelgan bo'lsa, javob o'sha
 * akkaunt nomidan yuboriladi.
 */
object PushStore {
    private const val PREFS = "mrgram_push"
    private const val SEEN_MAX = 300
    private const val DATA_MAX = 60

    /** Ilovada hozir ochiq akkaunt va ochiq chat (shu chatning xabarlari ko'rsatilmaydi) */
    @Volatile var activeUid: String = ""
    @Volatile var openChat: String = ""

    private val seen = LinkedHashSet<String>()
    private var seenLoaded = false

    private fun prefs(ctx: Context): SharedPreferences = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    /** accounts: [{id, username, token}] */
    fun saveAccounts(ctx: Context, accounts: JSONArray, active: String, base: String) {
        activeUid = active
        prefs(ctx).edit()
            .putString("accounts", accounts.toString())
            .putString("active", active)
            .putString("base", base)
            .apply()
    }

    fun active(ctx: Context): String = activeUid.ifEmpty { prefs(ctx).getString("active", "") ?: "" }

    /** Server manzili — faqat ilovaning o'zi saqlagani (push ichidagi manzilga token yuborilmaydi) */
    fun base(ctx: Context): String = (prefs(ctx).getString("base", "") ?: "").trimEnd('/')

    fun token(ctx: Context, uid: String?): String? {
        if (uid.isNullOrEmpty()) return null
        return try {
            val arr = JSONArray(prefs(ctx).getString("accounts", "[]") ?: "[]")
            (0 until arr.length()).map { arr.getJSONObject(it) }
                .firstOrNull { it.optString("id") == uid }
                ?.optString("token")
                ?.takeIf { it.isNotEmpty() }
        } catch (_: Exception) {
            null
        }
    }

    fun accountCount(ctx: Context): Int = try {
        JSONArray(prefs(ctx).getString("accounts", "[]") ?: "[]").length()
    } catch (_: Exception) {
        0
    }

    /** Bir xabar ikki yo'ldan (ilova ichidagi ulanish va push) kelsa — faqat bir marta ko'rsatiladi */
    @Synchronized
    fun claim(ctx: Context, key: String): Boolean {
        val p = prefs(ctx)
        if (!seenLoaded) {
            seenLoaded = true
            (p.getString("seen", "") ?: "").split(',').filter { it.isNotEmpty() }.forEach { seen.add(it) }
        }
        if (!seen.add(key)) return false
        while (seen.size > SEEN_MAX) seen.remove(seen.first())
        p.edit().putString("seen", seen.joinToString(",")).apply()
        return true
    }

    /** Bildirishnoma ma'lumoti (javob yozilgandan keyin uni qayta chizish uchun) */
    @Synchronized
    fun saveData(ctx: Context, tag: String, d: Map<String, String>) {
        val p = prefs(ctx)
        val all = try { JSONObject(p.getString("data", "{}") ?: "{}") } catch (_: Exception) { JSONObject() }
        all.remove(tag)
        all.put(tag, JSONObject(d))
        val keys = all.keys().asSequence().toList()
        if (keys.size > DATA_MAX) keys.take(keys.size - DATA_MAX).forEach { all.remove(it) }
        p.edit().putString("data", all.toString()).apply()
    }

    @Synchronized
    fun data(ctx: Context, tag: String): Map<String, String>? = try {
        val o = JSONObject(prefs(ctx).getString("data", "{}") ?: "{}").optJSONObject(tag)
        o?.keys()?.asSequence()?.associateWith { o.optString(it) }
    } catch (_: Exception) {
        null
    }

    @Synchronized
    fun dropData(ctx: Context, tag: String) {
        val p = prefs(ctx)
        val all = try { JSONObject(p.getString("data", "{}") ?: "{}") } catch (_: Exception) { return }
        if (all.remove(tag) != null) p.edit().putString("data", all.toString()).apply()
    }
}
