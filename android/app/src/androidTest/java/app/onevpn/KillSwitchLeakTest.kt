package app.onevpn

import android.app.Instrumentation
import android.net.VpnService
import android.os.ParcelFileDescriptor
import android.util.Base64
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.runner.lifecycle.ActivityLifecycleMonitorRegistry
import androidx.test.runner.lifecycle.Stage
import app.onevpn.data.AppSettings
import app.onevpn.model.ConnectionState
import app.onevpn.model.ImportedProfile
import app.onevpn.model.MasterStop
import app.onevpn.model.RoutingProfile
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import app.onevpn.vpn.OneVpnRuntime
import app.onevpn.vpn.OneVpnService
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.Timeout
import org.junit.runner.RunWith

/**
 * Checks on a real Android system whether another app can reach the internet
 * when the VPN fails. The other app is the adb shell, which the VPN covers.
 *
 * The working profile is WireGuard with made-up keys and an unreachable server:
 * it connects, captures all traffic and delivers none of it.
 */
@RunWith(AndroidJUnit4::class)
class KillSwitchLeakTest {
    private val instrumentation: Instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext
    private lateinit var settings: AppSettings

    /** A stuck step fails with its stack trace instead of using up the whole job. */
    @get:Rule
    val timeout: Timeout = Timeout.seconds(180)

    @Before
    fun setUp() {
        val requested = InstrumentationRegistry.getArguments().getString("killSwitchLeak") == "true"
        assumeTrue("Runs only from the Android kill switch workflow", requested)

        shell("appops set ${context.packageName} ACTIVATE_VPN allow")
        openApp()
        assertNull("VPN permission missing", VpnService.prepare(context))

        settings = AppSettings.fromContext(context)
        settings.setTunnelMode(TunnelMode.FULL_TUNNEL)
        settings.setRoutingProfile(RoutingProfile.FULL_SPEED)
        settings.addProfile(workingProfile())
        settings.addProfile(brokenProfile())
        settings.addProfile(failsLateProfile())
        assertTrue("The emulator has no internet, so this test proves nothing", otherAppIsOnline())
    }

    @After
    fun tearDown() {
        if (::settings.isInitialized) turnOff()
    }

    @Test
    fun failedSwitchBlocksInternetUntilReconnectedOrTurnedOff() {
        settings.setKillSwitch(true)
        connectWorkingProfile()

        connect("broken")
        val error = waitForError()
        assertTrue("Expected the kill switch to block: ${error.message}", error.blocksInternet)
        assertEquals(MasterStop.FULL_SPEED, OneVpnRuntime.activeStop.value)
        assertFalse("LEAK: another app went online after the VPN failed", otherAppIsOnline())

        connectWorkingProfile()

        connect("broken")
        waitForError()
        turnOff()
        assertTrue("Turning One VPN off must restore internet", waitUntilOnline())
    }

    @Test
    fun failedSwitchRestoresInternetWhenKillSwitchIsOff() {
        settings.setKillSwitch(false)
        connectWorkingProfile()

        connect("broken")
        assertFalse(waitForError().blocksInternet)
        assertTrue("Internet must return when the kill switch is off", waitUntilOnline())
    }

    @Test
    fun failedFirstConnectionDoesNotBlock() {
        settings.setKillSwitch(true)

        connect("broken")
        assertFalse(waitForError().blocksInternet)
        assertTrue("No protection was lost, so nothing should be blocked", waitUntilOnline())
    }

    /** Each start replaces the one before it, whose interface can still be open. */
    @Test
    fun quicklyRepeatedFirstConnectionsDoNotBlock() {
        settings.setKillSwitch(true)
        settings.setSelectedRouteId("fails-late")
        val before = OneVpnRuntime.connectionState.value
        repeat(10) {
            instrumentation.runOnMainSync { OneVpnService.start(context, MasterStop.FULL_SPEED) }
        }
        waitFor("the attempts to start") { it !== before }

        // An earlier attempt can report its error first, so wait until the last one has.
        val deadline = System.currentTimeMillis() + 5_000
        while (System.currentTimeMillis() < deadline) {
            val state = OneVpnRuntime.connectionState.value
            assertFalse("Blocked although nothing was protected", (state as? ConnectionState.Error)?.blocksInternet == true)
            Thread.sleep(20)
        }
        assertFalse(waitForError().blocksInternet)
        assertTrue("No protection was lost, so nothing should be blocked", waitUntilOnline())
    }

    private fun connectWorkingProfile() {
        connect("working")
        waitFor("connection") { it is ConnectionState.Connected }
        assertFalse("The test tunnel must capture other apps' traffic", otherAppIsOnline())
    }

    private fun connect(profileId: String) {
        settings.setSelectedRouteId(profileId)
        val before = OneVpnRuntime.connectionState.value
        instrumentation.runOnMainSync { OneVpnService.start(context, MasterStop.FULL_SPEED) }
        // The service starts later, so do not mistake the previous result for the new one.
        waitFor("the attempt to start") { it !== before }
    }

    private fun turnOff() {
        instrumentation.runOnMainSync { OneVpnService.stop(context) }
        waitFor("disconnect") { it is ConnectionState.Disconnected }
    }

    private fun waitForError(): ConnectionState.Error =
        waitFor("error") { it is ConnectionState.Error } as ConnectionState.Error

    private fun waitFor(what: String, condition: (ConnectionState) -> Boolean): ConnectionState {
        val deadline = System.currentTimeMillis() + 20_000
        while (System.currentTimeMillis() < deadline) {
            val state = OneVpnRuntime.connectionState.value
            if (condition(state)) return state
            Thread.sleep(20)
        }
        throw AssertionError("Timed out waiting for $what, state is ${OneVpnRuntime.connectionState.value}")
    }

    private fun waitUntilOnline(): Boolean = (1..5).any { otherAppIsOnline() }

    /**
     * The shell is a different app, so the VPN and kill switch apply to it.
     * tools/e2e_android_kill_switch.sh copies the script to the emulator.
     */
    private fun otherAppIsOnline(): Boolean {
        val result = shell("sh /data/local/tmp/check_online.sh").trim()
        assertTrue("No answer from the online check: '$result'", result in setOf("online", "offline"))
        return result == "online"
    }

    /** Android lets an app start its VPN service only while the app is open. */
    private fun openApp() {
        shell("am start -n ${context.packageName}/.MainActivity")
        val deadline = System.currentTimeMillis() + 30_000
        while (System.currentTimeMillis() < deadline) {
            var open = false
            instrumentation.runOnMainSync {
                open = ActivityLifecycleMonitorRegistry.getInstance()
                    .getActivitiesInStage(Stage.RESUMED).isNotEmpty()
            }
            if (open) return
            Thread.sleep(100)
        }
        throw AssertionError("The app did not open")
    }

    private fun shell(command: String): String {
        Log.i(TAG, "shell: $command")
        val output = ParcelFileDescriptor.AutoCloseInputStream(
            instrumentation.uiAutomation.executeShellCommand(command),
        ).bufferedReader().use { it.readText() }
        Log.i(TAG, "result: ${output.trim()}")
        return output
    }

    private fun workingProfile() = wireGuardProfile(id = "working", allowedIps = "0.0.0.0/0, ::/0")

    /** The engine rejects the address only after Android has created the VPN interface. */
    private fun failsLateProfile() = wireGuardProfile(id = "fails-late", allowedIps = "not-an-address")

    private fun wireGuardProfile(id: String, allowedIps: String): ImportedProfile {
        val key = { fill: Int -> Base64.encodeToString(ByteArray(32) { fill.toByte() }, Base64.NO_WRAP) }
        return ImportedProfile(
            id = id,
            name = "Kill switch test",
            host = "192.0.2.1",
            port = 51820,
            vpnProtocol = VPNProtocol.WIREGUARD,
            isFullMaskCapable = false,
            rawConfig = """
                [Interface]
                PrivateKey = ${key(7)}
                Address = 10.9.0.2/32
                DNS = 192.0.2.53

                [Peer]
                PublicKey = ${key(9)}
                Endpoint = 192.0.2.1:51820
                AllowedIPs = $allowedIps
            """.trimIndent(),
        )
    }

    /** VLESS has no engine on Android, so this profile always fails to connect. */
    private fun brokenProfile() = ImportedProfile(
        id = "broken",
        name = "Broken test",
        host = "192.0.2.2",
        port = 443,
        vpnProtocol = VPNProtocol.VLESS_REALITY,
        isFullMaskCapable = true,
        rawConfig = "vless://made-up",
    )

    private companion object {
        const val TAG = "KillSwitchLeakTest"
    }
}
