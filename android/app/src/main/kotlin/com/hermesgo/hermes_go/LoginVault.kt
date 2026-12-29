package com.hermesgo.hermes_go

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject

/** Opt-in passwords stay inside this app. Bind every record to its HTTPS
 *  endpoint (including mount path) and the certificate seen at successful login.
 *  All access is serialized on a worker thread. */
class LoginVault(context: Context) {
    private val prefs = context.getSharedPreferences("login-v1", Context.MODE_PRIVATE)
    private val alias = "hermes-go.login.v1"
    private fun store() = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    private fun key(): SecretKey {
        val existing = store().getKey(alias, null) as? SecretKey
        if (existing != null) return existing
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build())
        return generator.generateKey()
    }

    fun handle(operation: String, args: Map<*, *>): Any? {
        if (operation == "clear") {
            check(prefs.edit().clear().commit())
            store().deleteEntry(alias)
            return null
        }
        val scope = args["scope"] as String
        require(scope.matches(Regex("[A-F0-9]{64}")))
        val autoKey = "auto." + scope
        if (operation == "has") return prefs.contains(scope)
        if (operation == "auto") return prefs.getBoolean(autoKey, false)
        if (operation == "remove") {
            check(prefs.edit().remove(scope).remove(autoKey).commit())
            return null
        }
        val cert = args["certificate"] as String
        require(cert.matches(Regex("[A-F0-9]{64}")))
        val aad = (scope + "." + cert).toByteArray()
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        return when (operation) {
            "save" -> {
                val password = args["password"] as String
                val auto = args["auto"] == true
                require(password.isNotEmpty())
                cipher.init(Cipher.ENCRYPT_MODE, key())
                cipher.updateAAD(aad)
                val raw = JSONObject().put("password", password).put("auto", auto)
                    .toString().toByteArray()
                val encrypted = try { cipher.doFinal(raw) } finally { raw.fill(0) }
                check(cipher.iv.size == 12)
                val encoded = Base64.encodeToString(cipher.iv + encrypted, Base64.NO_WRAP)
                check(prefs.edit().putString(scope, encoded).putBoolean(autoKey, auto).commit())
                null
            }
            "read" -> {
                val encoded = prefs.getString(scope, null) ?: return null
                val data = Base64.decode(encoded, Base64.NO_WRAP)
                require(data.size > 28)
                cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 0, 12))
                cipher.updateAAD(aad)
                val raw = cipher.doFinal(data, 12, data.size - 12)
                try {
                    val json = JSONObject(String(raw, Charsets.UTF_8))
                    mapOf("password" to json.getString("password"), "auto" to json.getBoolean("auto"))
                } finally {
                    raw.fill(0)
                }
            }
            else -> throw IllegalArgumentException()
        }
    }
}
