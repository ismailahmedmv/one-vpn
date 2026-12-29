package app.onevpn.data

import android.content.Context
import android.content.SharedPreferences
import app.onevpn.model.AppTheme
import app.onevpn.model.DNSProvider
import app.onevpn.model.ImportedProfile
import app.onevpn.model.RoutingProfile
import app.onevpn.model.SplitTunnelMode
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import com.google.gson.JsonArray
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import java.security.SecureRandom

interface KeyValueStore {
    fun getString(key: String, defaultValue: String?): String?
    fun putString(key: String, value: String)
    fun getBoolean(key: String, defaultValue: Boolean): Boolean
    fun putBoolean(key: String, value: Boolean)
    fun getStringSet(key: String): Set<String>?
    fun putStringSet(key: String, values: Set<String>)
}

class SharedPreferencesKeyValueStore(
    private val prefs: SharedPreferences,
) : KeyValueStore {
    override fun getString(key: String, defaultValue: String?): String? =
        prefs.getString(key, defaultValue)

    override fun putString(key: String, value: String) {
        prefs.edit().putString(key, value).apply()
    }

    override fun getBoolean(key: String, defaultValue: Boolean): Boolean =
        prefs.getBoolean(key, defaultValue)

    override fun putBoolean(key: String, value: Boolean) {
        prefs.edit().putBoolean(key, value).apply()
    }

    override fun getStringSet(key: String): Set<String>? =
        prefs.getStringSet(key, null)?.toSet()

    override fun putStringSet(key: String, values: Set<String>) {
        prefs.edit().putStringSet(key, values.toSet()).apply()
    }
}

class InMemoryKeyValueStore : KeyValueStore {
    private val strings = mutableMapOf<String, String>()
    private val booleans = mutableMapOf<String, Boolean>()
    private val stringSets = mutableMapOf<String, Set<String>>()

    override fun getString(key: String, defaultValue: String?): String? =
        strings[key] ?: defaultValue

    override fun putString(key: String, value: String) {
        strings[key] = value
    }

    override fun getBoolean(key: String, defaultValue: Boolean): Boolean =
        booleans[key] ?: defaultValue

    override fun putBoolean(key: String, value: Boolean) {
        booleans[key] = value
    }

    override fun getStringSet(key: String): Set<String>? =
        stringSets[key]?.toSet()

    override fun putStringSet(key: String, values: Set<String>) {
        stringSets[key] = values.toSet()
    }
}

data class SettingsSnapshot(
    val theme: AppTheme,
    val tunnelMode: TunnelMode,
    val routingProfile: RoutingProfile,
    val preferredProtocol: VPNProtocol,
    val dnsProvider: DNSProvider,
    val selectedRouteId: String,
    val multiHop: Boolean,
    val splitMode: SplitTunnelMode,
    val regionalDirectBypass: Boolean,
    val lanBypass: Boolean,
    val trustedWifiPause: Boolean,
    val excludedAppPackages: Set<String> = emptySet(),
    val includedAppPackages: Set<String> = emptySet(),
    val customRules: List<String>,
    val tlsFragmentation: Boolean,
    val autoHotSwap: Boolean,
    val killSwitch: Boolean,
    val postQuantum: Boolean,
    val trafficPadding: Boolean,
    val blockAds: Boolean,
    val blockTrackers: Boolean,
    val biometricLock: Boolean,
    val hasSeenTrustCard: Boolean = false,
    /** Version of Cloudflare's terms the user accepted, or empty. */
    val acceptedCloudflareTerms: String = "",
    val anonymousId: String,
    val customProfiles: List<ImportedProfile>,
) {
    /** Active mode's app list; switching modes preserves both lists separately. */
    val selectedAppPackages: Set<String>
        get() = if (splitMode == SplitTunnelMode.EXCLUDE) excludedAppPackages else includedAppPackages

    val hasAcceptedCloudflareTerms: Boolean
        get() = acceptedCloudflareTerms == CloudflareTerms.VERSION

    val isFullMaskActive: Boolean
        get() = tunnelMode == TunnelMode.FULL_TUNNEL && routingProfile == RoutingProfile.FULL_MASK

    /**
     * Traffic padding activates automatically in Full Mask mode to conceal
     * packet timing and size patterns.
     */
    val effectiveTrafficPadding: Boolean
        get() = trafficPadding || isFullMaskActive

    /**
     * Multi-hop routing is only enabled while Full Mask mode is active.
     */
    val effectiveMultiHop: Boolean
        get() = multiHop && isFullMaskActive
}

/**
 * SharedPreferences-backed One VPN settings with parity across iOS and Android
 * and pure-JVM testability via [KeyValueStore].
 */
class AppSettings(
    private val store: KeyValueStore,
    private val secretStore: ProfileSecretStore = InMemoryProfileSecretStore(),
) {
    private val _state = MutableStateFlow(readSnapshot())
    val state: StateFlow<SettingsSnapshot> = _state.asStateFlow()

    val current: SettingsSnapshot
        get() = _state.value

    val isFullMaskActive: Boolean
        get() = current.isFullMaskActive

    val effectiveTrafficPadding: Boolean
        get() = current.effectiveTrafficPadding

    val effectiveMultiHop: Boolean
        get() = current.effectiveMultiHop

    fun setTheme(theme: AppTheme) {
        store.putString(KEY_THEME, theme.rawValue)
        update { it.copy(theme = theme) }
    }

    fun setTunnelMode(mode: TunnelMode) {
        store.putString(KEY_TUNNEL_MODE, mode.rawValue)
        update { it.copy(tunnelMode = mode) }
    }

    fun setRoutingProfile(profile: RoutingProfile) {
        store.putString(KEY_ROUTING_PROFILE, profile.rawValue)
        update { it.copy(routingProfile = profile) }
    }

    fun setPreferredProtocol(protocol: VPNProtocol) {
        store.putString(KEY_PREFERRED_PROTOCOL, protocol.rawValue)
        update { it.copy(preferredProtocol = protocol) }
    }

    fun setDnsProvider(provider: DNSProvider) {
        store.putString(KEY_DNS_PROVIDER, provider.rawValue)
        update { it.copy(dnsProvider = provider) }
    }

    fun setSelectedRouteId(routeId: String) {
        store.putString(KEY_SELECTED_ROUTE_ID, routeId)
        update { it.copy(selectedRouteId = routeId) }
    }

    fun setMultiHop(enabled: Boolean) {
        store.putBoolean(KEY_MULTI_HOP, enabled)
        update { it.copy(multiHop = enabled) }
    }

    fun setSplitMode(mode: SplitTunnelMode) {
        store.putString(KEY_SPLIT_MODE, mode.rawValue)
        update { it.copy(splitMode = mode) }
    }

    fun setRegionalDirectBypass(enabled: Boolean) {
        store.putBoolean(KEY_REGIONAL_DIRECT_BYPASS, enabled)
        update { it.copy(regionalDirectBypass = enabled) }
    }

    fun setLanBypass(enabled: Boolean) {
        store.putBoolean(KEY_LAN_BYPASS, enabled)
        update { it.copy(lanBypass = enabled) }
    }

    fun setTrustedWifiPause(enabled: Boolean) {
        store.putBoolean(KEY_TRUSTED_WIFI_PAUSE, enabled)
        update { it.copy(trustedWifiPause = enabled) }
    }

    fun isAppPackageSelected(packageName: String): Boolean =
        packageName in current.selectedAppPackages

    fun toggleAppPackage(packageName: String) {
        if (current.splitMode == SplitTunnelMode.EXCLUDE) {
            val updated = current.excludedAppPackages.toMutableSet()
            if (!updated.add(packageName)) updated.remove(packageName)
            store.putStringSet(KEY_EXCLUDED_APP_PACKAGES, updated)
            update { it.copy(excludedAppPackages = updated) }
        } else {
            val updated = current.includedAppPackages.toMutableSet()
            if (!updated.add(packageName)) updated.remove(packageName)
            store.putStringSet(KEY_INCLUDED_APP_PACKAGES, updated)
            update { it.copy(includedAppPackages = updated) }
        }
    }

    fun setHasSeenTrustCard(seen: Boolean) {
        store.putBoolean(KEY_HAS_SEEN_TRUST_CARD, seen)
        update { it.copy(hasSeenTrustCard = seen) }
    }

    fun acceptCloudflareTerms() {
        store.putString(KEY_ACCEPTED_CLOUDFLARE_TERMS, CloudflareTerms.VERSION)
        update { it.copy(acceptedCloudflareTerms = CloudflareTerms.VERSION) }
    }

    fun addCustomRule(rule: String) {
        val normalized = RoutingRules.normalize(rule)
        if (normalized.isEmpty() || normalized in current.customRules) return
        val updated = current.customRules + normalized
        store.putString(KEY_CUSTOM_RULES, encodeStringList(updated))
        update { it.copy(customRules = updated) }
    }

    fun removeCustomRule(rule: String) {
        val updated = current.customRules.filterNot { it == rule }
        store.putString(KEY_CUSTOM_RULES, encodeStringList(updated))
        update { it.copy(customRules = updated) }
    }

    fun setTlsFragmentation(enabled: Boolean) {
        store.putBoolean(KEY_TLS_FRAGMENTATION, enabled)
        update { it.copy(tlsFragmentation = enabled) }
    }

    fun setAutoHotSwap(enabled: Boolean) {
        store.putBoolean(KEY_AUTO_HOT_SWAP, enabled)
        update { it.copy(autoHotSwap = enabled) }
    }

    fun setKillSwitch(enabled: Boolean) {
        store.putBoolean(KEY_KILL_SWITCH, enabled)
        update { it.copy(killSwitch = enabled) }
    }

    fun setPostQuantum(enabled: Boolean) {
        store.putBoolean(KEY_POST_QUANTUM, enabled)
        update { it.copy(postQuantum = enabled) }
    }

    fun setTrafficPadding(enabled: Boolean) {
        store.putBoolean(KEY_TRAFFIC_PADDING, enabled)
        update { it.copy(trafficPadding = enabled) }
    }

    fun setBlockAds(enabled: Boolean) {
        store.putBoolean(KEY_BLOCK_ADS, enabled)
        update { it.copy(blockAds = enabled) }
    }

    fun setBlockTrackers(enabled: Boolean) {
        store.putBoolean(KEY_BLOCK_TRACKERS, enabled)
        update { it.copy(blockTrackers = enabled) }
    }

    fun setBiometricLock(enabled: Boolean) {
        store.putBoolean(KEY_BIOMETRIC_LOCK, enabled)
        update { it.copy(biometricLock = enabled) }
    }

    fun regenerateAnonymousId() {
        val generated = generateAnonymousId()
        store.putString(KEY_ANONYMOUS_ID, generated)
        update { it.copy(anonymousId = generated) }
    }

    fun rawConfigFor(profileId: String): String? =
        secretStore.getSecret(profileId)

    fun addProfile(profile: ImportedProfile) {
        if (profile.rawConfig.isNotEmpty()) {
            secretStore.putSecret(profile.id, profile.rawConfig)
        }
        val sanitized = profile.copy(rawConfig = "")
        val updated = listOf(sanitized) + current.customProfiles
        store.putString(KEY_CUSTOM_PROFILES, encodeProfiles(updated))
        store.putString(KEY_SELECTED_ROUTE_ID, sanitized.id)
        update { it.copy(customProfiles = updated, selectedRouteId = sanitized.id) }
    }

    fun removeProfile(profile: ImportedProfile) {
        secretStore.deleteSecret(profile.id)
        val updated = current.customProfiles.filterNot { it.id == profile.id }
        val nextRouteId = if (current.selectedRouteId == profile.id) {
            DEFAULT_ROUTE_ID
        } else {
            current.selectedRouteId
        }
        store.putString(KEY_CUSTOM_PROFILES, encodeProfiles(updated))
        store.putString(KEY_SELECTED_ROUTE_ID, nextRouteId)
        update { it.copy(customProfiles = updated, selectedRouteId = nextRouteId) }
    }

    private fun update(transform: (SettingsSnapshot) -> SettingsSnapshot) {
        _state.value = transform(_state.value)
    }

    private fun readSnapshot(): SettingsSnapshot {
        val existingId = store.getString(KEY_ANONYMOUS_ID, null)?.takeIf { it.isNotEmpty() }
        val anonymousId = existingId ?: generateAnonymousId().also {
            store.putString(KEY_ANONYMOUS_ID, it)
        }

        val savedRules = store.getString(KEY_CUSTOM_RULES, null)
        val customRules = if (savedRules != null) {
            decodeStringList(savedRules)
        } else {
            DEFAULT_CUSTOM_RULES
        }

        val savedProfiles = store.getString(KEY_CUSTOM_PROFILES, null)
        val customProfiles = if (savedProfiles != null) {
            var migrated = false
            val decoded = decodeProfiles(savedProfiles).map { profile ->
                if (profile.rawConfig.isNotEmpty()) {
                    secretStore.putSecret(profile.id, profile.rawConfig)
                    migrated = true
                    profile.copy(rawConfig = "")
                } else {
                    profile
                }
            }
            if (migrated) {
                store.putString(KEY_CUSTOM_PROFILES, encodeProfiles(decoded))
            }
            decoded
        } else {
            emptyList()
        }

        val splitMode = SplitTunnelMode.fromRawValue(store.getString(KEY_SPLIT_MODE, null))
        migrateLegacyAppPackages(splitMode)

        return SettingsSnapshot(
            theme = AppTheme.fromRawValue(store.getString(KEY_THEME, null)),
            tunnelMode = TunnelMode.fromRawValue(store.getString(KEY_TUNNEL_MODE, null)),
            routingProfile = RoutingProfile.fromRawValue(store.getString(KEY_ROUTING_PROFILE, null)),
            preferredProtocol = VPNProtocol.fromRawValueOrDefault(store.getString(KEY_PREFERRED_PROTOCOL, null)),
            dnsProvider = DNSProvider.fromRawValue(store.getString(KEY_DNS_PROVIDER, null)),
            selectedRouteId = store.getString(KEY_SELECTED_ROUTE_ID, DEFAULT_ROUTE_ID) ?: DEFAULT_ROUTE_ID,
            multiHop = store.getBoolean(KEY_MULTI_HOP, false),
            splitMode = splitMode,
            regionalDirectBypass = store.getBoolean(KEY_REGIONAL_DIRECT_BYPASS, false),
            lanBypass = store.getBoolean(KEY_LAN_BYPASS, true),
            trustedWifiPause = store.getBoolean(KEY_TRUSTED_WIFI_PAUSE, false),
            excludedAppPackages = store.getStringSet(KEY_EXCLUDED_APP_PACKAGES) ?: emptySet(),
            includedAppPackages = store.getStringSet(KEY_INCLUDED_APP_PACKAGES) ?: emptySet(),
            customRules = customRules,
            tlsFragmentation = store.getBoolean(KEY_TLS_FRAGMENTATION, true),
            autoHotSwap = store.getBoolean(KEY_AUTO_HOT_SWAP, true),
            killSwitch = store.getBoolean(KEY_KILL_SWITCH, true),
            postQuantum = store.getBoolean(KEY_POST_QUANTUM, true),
            trafficPadding = store.getBoolean(KEY_TRAFFIC_PADDING, false),
            blockAds = store.getBoolean(KEY_BLOCK_ADS, false),
            blockTrackers = store.getBoolean(KEY_BLOCK_TRACKERS, false),
            biometricLock = store.getBoolean(KEY_BIOMETRIC_LOCK, false),
            hasSeenTrustCard = store.getBoolean(KEY_HAS_SEEN_TRUST_CARD, false),
            acceptedCloudflareTerms = store.getString(KEY_ACCEPTED_CLOUDFLARE_TERMS, null).orEmpty(),
            anonymousId = anonymousId,
            customProfiles = customProfiles,
        )
    }

    /**
     * Versions up to 1.0.9 kept one app list for both modes. Moves it to the
     * active mode's list, once, so an update never drops the user's choices.
     * The old key stays in place, unread, so going back to an old version works.
     */
    private fun migrateLegacyAppPackages(splitMode: SplitTunnelMode) {
        if (store.getStringSet(KEY_EXCLUDED_APP_PACKAGES) != null ||
            store.getStringSet(KEY_INCLUDED_APP_PACKAGES) != null
        ) {
            return
        }
        val legacy = store.getStringSet(KEY_LEGACY_APP_PACKAGES) ?: return
        val key = if (splitMode == SplitTunnelMode.EXCLUDE) KEY_EXCLUDED_APP_PACKAGES else KEY_INCLUDED_APP_PACKAGES
        store.putStringSet(key, legacy)
    }

    companion object {
        private const val PREFS_NAME = "one_vpn_settings"
        const val DEFAULT_ROUTE_ID = "auto-stealth-cn"
        val DEFAULT_CUSTOM_RULES: List<String> = emptyList()

        private const val KEY_THEME = "appTheme"
        private const val KEY_TUNNEL_MODE = "tunnelMode"
        private const val KEY_ROUTING_PROFILE = "routingProfile"
        private const val KEY_PREFERRED_PROTOCOL = "preferredProtocol"
        private const val KEY_DNS_PROVIDER = "dnsProvider"
        private const val KEY_SELECTED_ROUTE_ID = "selectedRouteId"
        private const val KEY_MULTI_HOP = "multiHop"
        private const val KEY_SPLIT_MODE = "splitMode"
        private const val KEY_REGIONAL_DIRECT_BYPASS = "regionalDirectBypass"
        private const val KEY_LAN_BYPASS = "lanBypass"
        private const val KEY_TRUSTED_WIFI_PAUSE = "trustedWifiPause"
        private const val KEY_EXCLUDED_APP_PACKAGES = "excludedAppPackages"
        private const val KEY_INCLUDED_APP_PACKAGES = "includedAppPackages"
        /** Read only by [migrateLegacyAppPackages]. */
        private const val KEY_LEGACY_APP_PACKAGES = "selectedAppPackages"
        private const val KEY_HAS_SEEN_TRUST_CARD = "hasSeenTrustCard"
        private const val KEY_ACCEPTED_CLOUDFLARE_TERMS = "acceptedCloudflareTerms"
        private const val KEY_CUSTOM_RULES = "customRules"
        private const val KEY_TLS_FRAGMENTATION = "tlsFragmentation"
        private const val KEY_AUTO_HOT_SWAP = "autoHotSwap"
        private const val KEY_KILL_SWITCH = "killSwitch"
        private const val KEY_POST_QUANTUM = "postQuantum"
        private const val KEY_TRAFFIC_PADDING = "trafficPadding"
        private const val KEY_BLOCK_ADS = "blockAds"
        private const val KEY_BLOCK_TRACKERS = "blockTrackers"
        private const val KEY_BIOMETRIC_LOCK = "biometricLock"
        private const val KEY_ANONYMOUS_ID = "anonymousID"
        private const val KEY_CUSTOM_PROFILES = "customProfiles"

        private val random = SecureRandom()

        fun fromContext(context: Context): AppSettings {
            val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            return AppSettings(
                store = SharedPreferencesKeyValueStore(prefs),
                secretStore = AndroidKeystoreProfileSecretStore(context),
            )
        }

        fun generateAnonymousId(): String =
            (0 until 4).joinToString(" ") { (1000 + random.nextInt(9000)).toString() }

        private fun encodeStringList(items: List<String>): String {
            val array = JsonArray()
            items.forEach { array.add(it) }
            return array.toString()
        }

        private fun decodeStringList(raw: String): List<String> =
            try {
                JsonParser.parseString(raw).asJsonArray.mapNotNull { el ->
                    if (!el.isJsonNull) el.asString else null
                }
            } catch (_: Exception) {
                DEFAULT_CUSTOM_RULES
            }

        private fun encodeProfiles(profiles: List<ImportedProfile>): String {
            val array = JsonArray()
            for (p in profiles) {
                val obj = JsonObject().apply {
                    addProperty("id", p.id)
                    addProperty("name", p.name)
                    addProperty("host", p.host)
                    addProperty("port", p.port)
                    addProperty("vpnProtocol", p.vpnProtocol.rawValue)
                    addProperty("isFullMaskCapable", p.isFullMaskCapable)
                    addProperty("rawConfig", "")
                }
                array.add(obj)
            }
            return array.toString()
        }

        private fun decodeProfiles(raw: String): List<ImportedProfile> =
            try {
                JsonParser.parseString(raw).asJsonArray.mapNotNull { element ->
                    val obj = element.asJsonObject
                    val id = obj.get("id")?.asString ?: return@mapNotNull null
                    val name = obj.get("name")?.asString ?: return@mapNotNull null
                    val host = obj.get("host")?.asString ?: return@mapNotNull null
                    val port = obj.get("port")?.asInt ?: 443
                    val proto = VPNProtocol.fromRawValueOrDefault(obj.get("vpnProtocol")?.asString)
                    val mask = obj.get("isFullMaskCapable")?.asBoolean ?: proto.isFullMaskCapable
                    val rawConfig = obj.get("rawConfig")?.asString ?: ""
                    ImportedProfile(
                        id = id,
                        name = name,
                        host = host,
                        port = port,
                        vpnProtocol = proto,
                        isFullMaskCapable = mask,
                        rawConfig = rawConfig,
                    )
                }
            } catch (_: Exception) {
                emptyList()
            }
    }
}
