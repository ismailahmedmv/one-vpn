package app.onevpn.data

import android.content.res.AssetManager
import app.onevpn.model.BootstrapCatalog
import app.onevpn.model.BootstrapTactics
import app.onevpn.model.RoutingProfile
import app.onevpn.model.ServerNode
import app.onevpn.model.VPNProtocol
import com.google.gson.JsonArray
import com.google.gson.JsonObject
import com.google.gson.JsonParser
import java.io.InputStream

/**
 * Loads the bundled zero-server free route catalog (`free-bootstrap-catalog.json`)
 * and builds deterministic protocol failover ladders matching iOS.
 */
class ServerCatalog(
    val servers: List<ServerNode> = emptyList(),
    val tactics: BootstrapTactics? = null,
) {
    fun route(id: String): ServerNode? = servers.firstOrNull { it.id == id }

    fun failoverSequence(
        server: ServerNode?,
        profile: RoutingProfile,
        preferred: VPNProtocol,
    ): List<VPNProtocol> {
        if (preferred != VPNProtocol.AUTOMATIC) {
            return listOf(preferred)
        }
        val defaultOrder = VPNProtocol.failoverOrder(profile)
        if (server == null) return defaultOrder
        val supported = server.protocols.mapNotNull { VPNProtocol.fromRawValue(it) }.toSet()
        val filtered = defaultOrder.filter { it in supported }
        return filtered.ifEmpty { defaultOrder }
    }

    companion object {
        const val ASSET_BOOTSTRAP_CATALOG = "free-bootstrap-catalog.json"

        fun fromAssets(assets: AssetManager): ServerCatalog =
            try {
                assets.open(ASSET_BOOTSTRAP_CATALOG).use { fromStream(it) }
            } catch (_: Exception) {
                ServerCatalog()
            }

        fun fromStream(stream: InputStream): ServerCatalog =
            fromJson(stream.bufferedReader().use { it.readText() })

        fun fromJson(json: String): ServerCatalog {
            val catalog = parseCatalog(json)
            return ServerCatalog(
                servers = catalog.servers,
                tactics = catalog.tactics,
            )
        }

        fun parseCatalog(json: String): BootstrapCatalog {
            val root = JsonParser.parseString(json).asJsonObject
            val tacticsObj = root.getAsJsonObject("tactics")
            val tactics = BootstrapTactics(
                handshakeTimeoutMs = tacticsObj.getIntOrDefault("handshakeTimeoutMs", 4000),
                staggerDelayMs = tacticsObj.getIntOrDefault("staggerDelayMs", 350),
                tlsFragment = tacticsObj.getBoolOrDefault("tlsFragment", true),
                replayLastKnownGood = tacticsObj.getBoolOrDefault("replayLastKnownGood", true),
                autoHotSwapOnNetworkChange = tacticsObj.getBoolOrDefault("autoHotSwapOnNetworkChange", true),
                fullMaskFailoverOrder = tacticsObj.getStringList("fullMaskFailoverOrder"),
                fullSpeedFailoverOrder = tacticsObj.getStringList("fullSpeedFailoverOrder"),
            )
            val serversArray = root.getAsJsonArray("servers") ?: JsonArray()
            val servers = serversArray.map { element ->
                val obj = element.asJsonObject
                ServerNode(
                    id = obj.getStringOrEmpty("id"),
                    name = obj.getStringOrEmpty("name"),
                    countryCode = obj.getStringOrEmpty("countryCode"),
                    city = obj.getStringOrEmpty("city"),
                    endpointHint = obj.getStringOrEmpty("endpointHint"),
                    protocols = obj.getStringList("protocols"),
                    stealthRecommended = obj.getBoolOrDefault("stealthRecommended", false),
                    freeTier = obj.getBoolOrDefault("freeTier", true),
                    zeroServerCost = obj.getBoolOrDefault("zeroServerCost", true),
                )
            }
            return BootstrapCatalog(
                schemaVersion = root.getIntOrDefault("schemaVersion", 1),
                zeroServerCost = root.getBoolOrDefault("zeroServerCost", true),
                bootstrapPlaceholder = root.getBoolOrDefault("bootstrapPlaceholder", false),
                tactics = tactics,
                servers = servers,
            )
        }

        private fun JsonObject.getStringOrEmpty(key: String): String =
            if (has(key) && !get(key).isJsonNull) get(key).asString else ""

        private fun JsonObject.getIntOrDefault(key: String, default: Int): Int =
            if (has(key) && !get(key).isJsonNull) get(key).asInt else default

        private fun JsonObject.getBoolOrDefault(key: String, default: Boolean): Boolean =
            if (has(key) && !get(key).isJsonNull) get(key).asBoolean else default

        private fun JsonObject.getStringList(key: String): List<String> {
            if (!has(key) || !get(key).isJsonArray) return emptyList()
            return getAsJsonArray(key).mapNotNull { el ->
                if (!el.isJsonNull) el.asString else null
            }
        }
    }
}
