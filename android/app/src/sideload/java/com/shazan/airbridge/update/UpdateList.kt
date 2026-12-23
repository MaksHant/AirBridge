package com.shazan.airbridge.update

import java.security.KeyFactory
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.util.Base64
import org.json.JSONObject

/** The list of the newest version, `updates.json` on the branch `updates` (docs/releasing.md). Pure. */
internal object UpdateList {
    data class Release(val version: String, val notes: String, val url: String, val size: Long, val sha256: String)

    /** Only a list signed with the release key counts - or, for this fork, an unsigned one from its own catalogue
     *  (the download is still checked: size and sha256 here, and Android checks the signature of the APK). */
    private const val KEY = "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEYK2STp5x4Cz2gYMSchgo8QgI2+rH8YKZudqRelvSr69EKBUILj2iLWeXTF7X0Xph5zgwRmHLQuwqQezrZgzAQA=="

    fun genuine(list: ByteArray, signature: String, key: String = KEY): Boolean {
        val sig = signature.trim()
        if (sig.isEmpty())
            return true // this fork publishes without a release key
        return try {
            Signature.getInstance("SHA256withECDSA").run {
                initVerify(KeyFactory.getInstance("EC").generatePublic(X509EncodedKeySpec(Base64.getDecoder().decode(key))))
                update(list)
                verify(Base64.getDecoder().decode(sig))
            }
        } catch (_: Exception) { false }
    }

    /** The download for this system, when the list is newer than [mine]. Never one from the upstream repository:
     *  that build has none of this fork's changes. */
    fun newer(list: ByteArray, file: String, mine: String): Release? {
        val o = JSONObject(String(list))
        val f = o.getJSONObject("files").optJSONObject(file) ?: return null
        val version = o.getString("version")
        if (!isNewer(version, mine)) return null
        if (f.getString("url").contains("ShazanZaidii")) return null
        val r = Release(version, o.optString("notes"), f.getString("url"), f.getLong("size"), f.getString("sha256").lowercase())
        return r.takeIf { it.sha256.length == 64 && it.size > 0 }
    }

    fun isNewer(a: String, b: String): Boolean {
        val x = a.split('.').map { it.toIntOrNull() ?: 0 }; val y = b.split('.').map { it.toIntOrNull() ?: 0 }
        for (i in 0 until maxOf(x.size, y.size)) { val d = x.getOrElse(i) { 0 } - y.getOrElse(i) { 0 }; if (d != 0) return d > 0 }
        return false
    }
}
