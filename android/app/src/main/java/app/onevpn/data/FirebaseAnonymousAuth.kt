package app.onevpn.data

import com.google.gson.JsonParser
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

data class FirebaseAnonymousSession(
    val uid: String,
    val refreshToken: String,
)

sealed class FirebaseAnonymousAuthException(message: String) : Exception(message) {
    class NotConfigured : FirebaseAnonymousAuthException("Firebase config not bundled")
    class InvalidResponse : FirebaseAnonymousAuthException("Invalid Firebase anonymous auth response")
    class ServerError(val statusCode: Int) : FirebaseAnonymousAuthException("Firebase auth failed with HTTP $statusCode")
}

interface FirebaseHttpClient {
    fun postJson(url: String, body: String): Pair<Int, String>
}

class HttpUrlConnectionFirebaseClient : FirebaseHttpClient {
    override fun postJson(url: String, body: String): Pair<Int, String> {
        val conn = (URL(url).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 15_000
            readTimeout = 15_000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
        }
        return try {
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
            code to text
        } finally {
            conn.disconnect()
        }
    }
}

/**
 * Optional, zero-SDK Firebase Anonymous Auth client backed strictly by
 * [ProfileSecretStore] (`AndroidKeyStore` AES-256-GCM on device).
 *
 * Zero Analytics/Crashlytics dependencies: returns [FirebaseAnonymousAuthException.NotConfigured]
 * cleanly when no Firebase API key is configured, leaving the local 16-digit
 * Anonymous ID active offline.
 */
class FirebaseAnonymousAuthService(
    private val secretStore: ProfileSecretStore,
    private val httpClient: FirebaseHttpClient = HttpUrlConnectionFirebaseClient(),
    private val apiKeyProvider: () -> String? = { null },
) {
    val isConfigured: Boolean
        get() = !apiKeyProvider().isNullOrBlank()

    val currentSession: FirebaseAnonymousSession?
        get() {
            val uid = secretStore.getSecret(KEY_UID)?.takeIf { it.isNotEmpty() } ?: return null
            val token = secretStore.getSecret(KEY_REFRESH_TOKEN)?.takeIf { it.isNotEmpty() } ?: return null
            return FirebaseAnonymousSession(uid = uid, refreshToken = token)
        }

    fun signInAnonymously(): FirebaseAnonymousSession {
        val apiKey = apiKeyProvider()?.trim()?.takeIf { it.isNotEmpty() }
            ?: throw FirebaseAnonymousAuthException.NotConfigured()
        val url = buildSignUpUrl(apiKey)
        val (statusCode, body) = httpClient.postJson(url, "{}")
        if (statusCode !in 200..299) {
            throw FirebaseAnonymousAuthException.ServerError(statusCode)
        }
        val session = parseSignUpResponse(body)
        secretStore.putSecret(KEY_UID, session.uid)
        secretStore.putSecret(KEY_REFRESH_TOKEN, session.refreshToken)
        return session
    }

    fun signOut() {
        secretStore.deleteSecret(KEY_UID)
        secretStore.deleteSecret(KEY_REFRESH_TOKEN)
    }

    companion object {
        const val KEY_UID = "firebase.anonymous.uid"
        const val KEY_REFRESH_TOKEN = "firebase.anonymous.refreshToken"

        fun buildSignUpUrl(apiKey: String): String {
            val encoded = URLEncoder.encode(apiKey, "UTF-8")
            return "https://identitytoolkit.googleapis.com/v1/accounts:signUp?key=$encoded"
        }

        fun parseSignUpResponse(rawJson: String): FirebaseAnonymousSession =
            try {
                val obj = JsonParser.parseString(rawJson).asJsonObject
                val uid = obj.get("localId")?.asString?.takeIf { it.isNotEmpty() }
                    ?: throw FirebaseAnonymousAuthException.InvalidResponse()
                val token = obj.get("refreshToken")?.asString?.takeIf { it.isNotEmpty() }
                    ?: throw FirebaseAnonymousAuthException.InvalidResponse()
                FirebaseAnonymousSession(uid = uid, refreshToken = token)
            } catch (e: FirebaseAnonymousAuthException) {
                throw e
            } catch (_: Exception) {
                throw FirebaseAnonymousAuthException.InvalidResponse()
            }
    }
}
