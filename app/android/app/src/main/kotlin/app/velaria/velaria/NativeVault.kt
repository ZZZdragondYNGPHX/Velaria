package app.velaria.velaria

import android.content.Context
import android.content.SharedPreferences
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.io.IOException
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Platform storage behind the core's existing SecretStore. */
object NativeVault {
    private const val ALIAS = "velaria.model-secrets.v1"
    private lateinit var preferences: SharedPreferences

    fun initialize(context: Context) {
        preferences = context.applicationContext.getSharedPreferences("model-secrets", Context.MODE_PRIVATE)
        // Credential availability is checked when a model is used. A platform
        // vault failure must not prevent Flutter from opening offline works.
        try {
            System.loadLibrary("native_adapter")
            initializeNative()
        } catch (_: LinkageError) {
            // Backend.load reports installation errors through the normal UI.
        } catch (_: Exception) {
            // The existing SecretStore boundary reports an unavailable vault.
        }
    }

    @JvmStatic private external fun initializeNative(): Boolean

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .build())
        return generator.generateKey()
    }

    @JvmStatic @Synchronized
    fun putSecret(reference: String, secret: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val encrypted = cipher.doFinal(secret.toByteArray(Charsets.UTF_8))
        val value = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(encrypted, Base64.NO_WRAP)
        if (!preferences.edit().putString(reference, value).commit()) throw IOException("Credential write failed")
    }

    @JvmStatic @Synchronized
    fun getSecret(reference: String): String {
        val value = preferences.getString(reference, null) ?: throw IOException("Credential missing")
        val pieces = value.split(':', limit = 2)
        if (pieces.size != 2) throw IOException("Credential unavailable")
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, Base64.decode(pieces[0], Base64.NO_WRAP)))
        return String(cipher.doFinal(Base64.decode(pieces[1], Base64.NO_WRAP)), Charsets.UTF_8)
    }

    @JvmStatic @Synchronized
    fun previousSecret(reference: String): String? {
        if (!preferences.contains(reference)) return null
        return getSecret(reference)
    }

    @JvmStatic @Synchronized
    fun removeSecret(reference: String): Boolean {
        return preferences.edit().remove(reference).commit()
    }
}
