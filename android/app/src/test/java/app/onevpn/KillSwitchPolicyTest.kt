package app.onevpn

import app.onevpn.model.MasterStop
import app.onevpn.vpn.KillSwitchPolicy
import org.junit.Assert.assertEquals
import org.junit.Test

class KillSwitchPolicyTest {
    @Test
    fun blocksOnlyWhenFullProtectionIsLostWithKillSwitchOn() {
        for (killSwitch in listOf(true, false)) {
            for (wasProtected in listOf(true, false)) {
                for (stop in MasterStop.entries) {
                    val tunnelMode = stop == MasterStop.FULL_SPEED || stop == MasterStop.FULL_MASK
                    assertEquals(
                        "killSwitch=$killSwitch wasProtected=$wasProtected stop=$stop",
                        killSwitch && wasProtected && tunnelMode,
                        KillSwitchPolicy.shouldBlock(killSwitch, stop, wasProtected),
                    )
                }
            }
        }
    }
}
