package app.onevpn.vpn

import app.onevpn.model.MasterStop

/** Decides when a failed connection must block traffic instead of letting it out directly. */
object KillSwitchPolicy {
    const val RETRY_DELAY_MS = 30_000L
    const val BLOCKED_HINT = "The kill switch is blocking internet. Retrying. Turn One VPN off to go online."

    /**
     * @param wasProtected all traffic was already going through the VPN. A first
     * connection that fails blocks nothing, because no protection was lost.
     */
    fun shouldBlock(killSwitch: Boolean, stop: MasterStop, wasProtected: Boolean): Boolean =
        killSwitch && wasProtected && (stop == MasterStop.FULL_SPEED || stop == MasterStop.FULL_MASK)
}
