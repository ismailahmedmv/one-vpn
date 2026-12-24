package app.onevpn.vpn

import app.onevpn.model.ConnectionState
import app.onevpn.model.MasterStop
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Shared in-process runtime state bridge synchronizing [OneVpnService],
 * [OneVpnTileService], and the Jetpack Compose UI.
 */
object OneVpnRuntime {
    private val _connectionState = MutableStateFlow<ConnectionState>(ConnectionState.Disconnected)
    val connectionState: StateFlow<ConnectionState> = _connectionState.asStateFlow()

    private val _activeStop = MutableStateFlow(MasterStop.OFF)
    val activeStop: StateFlow<MasterStop> = _activeStop.asStateFlow()

    fun publish(state: ConnectionState, stop: MasterStop) {
        _connectionState.value = state
        _activeStop.value = stop
    }
}
