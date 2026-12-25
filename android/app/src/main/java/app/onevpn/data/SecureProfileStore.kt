package app.onevpn.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.util.concurrent.ConcurrentHashMap
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Abstraction for storing sensitive imported profile configurations (private
 * keys, UUIDs, credentials) outside plaintext SharedPreferences JSON.
 */
interface ProfileSecretStore {
    fun putSecret(id: String, secret: String)
    fun getSecret(id: String): String?
    fun deleteSecret(id: String)
}

/**
 * Thread-safe in-memory secret store used for deterministic JVM unit tests.
 */
class InMemoryProfileSecretStore : ProfileSecretStore {
    private val storage = ConcurrentHashMap<String, String>()

    override fun putSecret(id: String, secret: String) {
        storage[id] = secret
    }

    override fun getSecret(id: String): String? = storage[id]

    override fun deleteSecret(id: String) {
        storage.remove(id)
    }
}

/**
 * Zero-dependency AndroidKeyStore AES-256-GCM secret store (`minSdk = 26`).
 * Stores a random 12-byte IV + ciphertext (Base64) per profile inside private
 * SharedPreferences (`allowBackup = false`).
 */
class AndroidKeystoreProfileSecretStore(
    context: Context,
    private val prefsName: String = DEFAULT_PREFS_NAME,
    private val keyAlias: String = DEFAULT_KEY_ALIAS,
) : ProfileSecretStore {
    private val prefs = context.applicationContext.getSharedPreferences(prefsName, Context.MODE_PRIVATE)

    override fun putSecret(id: String, secret: String) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateMasterKey())
        val iv = cipher.iv
        val ciphertext = cipher.doFinal(secret.toByteArray(Charsets.UTF_8))
        val encoded = Base64.encodeToString(iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(ciphertext, Base64.NO_WRAP)
        prefs.edit().putString(id, encoded).apply()
    }

    override fun getSecret(id: String): String? {
        val encoded = prefs.getString(id, null) ?: return null
        val sep = encoded.indexOf(':')
        if (sep <= 0 || sep >= encoded.length - 1) return null
        return try {
            val iv = Base64.decode(encoded.substring(0, sep), Base64.NO_WRAP)
            val ciphertext = Base64.decode(encoded.substring(sep + 1), Base64.NO_WRAP)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateMasterKey(), GCMParameterSpec(GCM_TAG_BITS, iv))
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    override fun deleteSecret(id: String) {
        prefs.edit().remove(id).apply()
    }

    private fun getOrCreateMasterKey(): SecretKey {
        val keyStore = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        val existing = keyStore.getKey(keyAlias, null) as? SecretKey
        if (existing != null) return existing

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            keyAlias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        generator.init(spec)
        return generator.generateKey()
    }

    companion object {
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val DEFAULT_PREFS_NAME = "one_vpn_profile_secrets"
        private const val DEFAULT_KEY_ALIAS = "one_vpn_profile_master_key"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_TAG_BITS = 128
    }
}
