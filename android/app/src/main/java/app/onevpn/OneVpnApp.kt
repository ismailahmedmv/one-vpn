package app.onevpn

import android.app.Application
import app.onevpn.data.AppSettings
import app.onevpn.data.RoutingRules
import app.onevpn.data.ServerCatalog

class OneVpnApp : Application() {
    lateinit var appSettings: AppSettings
        private set
    lateinit var serverCatalog: ServerCatalog
        private set
    lateinit var routingRules: RoutingRules
        private set

    override fun onCreate() {
        super.onCreate()
        appSettings = AppSettings.fromContext(this)
        serverCatalog = ServerCatalog.fromAssets(assets)
        routingRules = RoutingRules.fromAssets(assets)
    }
}
