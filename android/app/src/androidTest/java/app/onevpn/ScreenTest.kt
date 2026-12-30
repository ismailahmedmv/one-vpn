package app.onevpn

import android.graphics.Bitmap
import android.graphics.Point
import android.graphics.Rect
import android.os.Build
import android.os.ParcelFileDescriptor
import android.view.ScrollCaptureTarget
import android.view.View
import android.view.ViewGroup
import android.view.inspector.WindowInspector
import androidx.test.core.app.ActivityScenario
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.uiautomator.By
import androidx.test.uiautomator.BySelector
import androidx.test.uiautomator.StaleObjectException
import androidx.test.uiautomator.UiDevice
import androidx.test.uiautomator.UiObject2
import androidx.test.uiautomator.Until
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.AppTheme
import app.onevpn.model.ConnectionState
import app.onevpn.model.DNSProvider
import app.onevpn.model.MasterStop
import app.onevpn.model.RoutingProfile
import app.onevpn.model.SplitTunnelMode
import app.onevpn.model.TunnelMode
import app.onevpn.model.VPNProtocol
import app.onevpn.vpn.OneVpnRuntime
import app.onevpn.vpn.OneVpnService
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckPreset
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResult.AccessibilityCheckResultType
import com.google.android.apps.common.testing.accessibility.framework.Parameters
import com.google.android.apps.common.testing.accessibility.framework.uielement.AccessibilityHierarchyAndroid
import com.google.android.apps.common.testing.accessibility.framework.uielement.ViewHierarchyElement
import com.google.android.apps.common.testing.accessibility.framework.utils.contrast.BitmapImage
import java.io.ByteArrayOutputStream
import java.util.Locale
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith

/**
 * Opens every screen, checks it with Google's accessibility checks and takes a
 * screenshot, then uses the controls. Run by tools/e2e_android_screens.sh, on a
 * build without the Cloudflare engine, so no test can register a device.
 */
@RunWith(AndroidJUnit4::class)
class ScreenTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val device = UiDevice.getInstance(instrumentation)
    private val app = instrumentation.targetContext.applicationContext as OneVpnApp
    private val settings get() = app.appSettings
    private var scenario: ActivityScenario<MainActivity>? = null
    private val scrolls = mutableListOf<String>()

    @Before
    fun setUp() {
        assertNull(
            "These tests must run on a build without the Cloudflare engine",
            runCatching { Class.forName("onevpncore.Onevpncore") }.getOrNull(),
        )
        shell("appops set ${app.packageName} ACTIVATE_VPN allow")
        shell("pm grant ${app.packageName} android.permission.POST_NOTIFICATIONS")
        settings.setTheme(AppTheme.LIGHT)
        settings.setTunnelMode(TunnelMode.FULL_TUNNEL)
        settings.setRoutingProfile(RoutingProfile.FULL_SPEED)
        settings.setHasSeenTrustCard(true)
        settings.setBiometricLock(false)
    }

    @After
    fun tearDown() {
        scenario?.close()
        publish(ConnectionState.Disconnected, MasterStop.OFF)
        settings.setBiometricLock(false)
        shell("settings put system font_scale 1.0")
    }

    @Test
    fun everyScreenIsAccessible() {
        val problems = mutableListOf<String>()
        for (fontScale in listOf("1.0", "2.0")) {
            shell("settings put system font_scale $fontScale")
            for (theme in AppTheme.entries) {
                settings.setTheme(theme)
                openApp()
                val look = "${theme.name.lowercase()}-font$fontScale"
                try {
                    problems += checkWhileScrolling("home-$look")

                    openTab("Servers")
                    expand("Trouble connecting?")
                    expand("My own server")
                    scrollToTop()
                    problems += checkWhileScrolling("servers-$look")
                    scrollToTop()
                    find(By.desc("Import config")).click()
                    find(By.textStartsWith("Paste text instead")).click()
                    problems += check("import-$look")
                    device.pressBack()
                    device.wait(Until.gone(By.text("Import server config")), WAIT)

                    openTab("Apps")
                    expand("Advanced")
                    scrollToTop()
                    problems += checkWhileScrolling("apps-$look")
                    scrollToTop()
                    scrollTo(By.textStartsWith("Add App")).click()
                    find(By.text("Done"))
                    problems += check("app-picker-$look")
                    find(By.text("Done")).click()

                    openTab("Settings")
                    expand("Advanced settings")
                    scrollToTop()
                    problems += checkWhileScrolling("settings-$look")
                } catch (e: AssertionError) {
                    problems += "$look: ${e.message}"
                } catch (e: StaleObjectException) {
                    problems += "$look: ${e.stackTraceToString().take(1500)}"
                }
                scenario?.close()
            }
        }
        assertTrue(problems.distinct().joinToString("\n", "\n"), problems.isEmpty())
    }

    @Test
    fun everyConnectionStateIsAccessible() {
        val states = listOf(
            Triple("connecting", ConnectionState.Connecting(1, VPNProtocol.MASQUE, "Starting encrypted tunnel…"), MasterStop.FULL_SPEED),
            Triple("dns", connected("Cloudflare", MasterStop.DNS_ONLY), MasterStop.DNS_ONLY),
            Triple("speed", connected("Automatic", MasterStop.FULL_SPEED), MasterStop.FULL_SPEED),
            Triple("mask", connected("United Kingdom", MasterStop.FULL_MASK), MasterStop.FULL_MASK),
            Triple("error", ConnectionState.Error("The network did not answer."), MasterStop.OFF),
            Triple("blocked", ConnectionState.Error("The network did not answer.", blocksInternet = true), MasterStop.FULL_SPEED),
        )
        val problems = mutableListOf<String>()
        for (theme in AppTheme.entries) {
            settings.setTheme(theme)
            openApp()
            for ((name, state, stop) in states) {
                publish(state, stop)
                problems += check("state-$name-${theme.name.lowercase()}")
            }
            scenario?.close()
        }
        assertTrue(problems.distinct().joinToString("\n", "\n"), problems.isEmpty())
    }

    @Test
    fun firstConnectionExplainsModesAndNeverLooksProtectedWhenItFails() {
        settings.setHasSeenTrustCard(false)
        openApp()
        mode(MasterStop.FULL_SPEED).click()
        find(By.text("Before you connect"))
        check("intro")
        find(By.text("Cancel")).click()
        find(By.text("Not protected"))
        assertFalse(settings.current.hasSeenTrustCard)

        // Tor needs an engine too, and it never asks for Cloudflare's terms.
        settings.setSelectedRouteId("tor-exit-de")
        mode(MasterStop.FULL_MASK).click()
        find(By.text("Continue")).click()
        find(By.text("Couldn't connect"), 30_000)
        assertNull(device.findObject(By.textStartsWith("Protected")))
        settings.setSelectedRouteId("auto-stealth-cn")
    }

    /** This build has no Cloudflare engine, so agreeing registers nothing and the connection fails. */
    @Test
    fun cloudflareTermsComeBeforeTheFirstConnection() {
        assertFalse("Clear the app's data first", settings.current.hasAcceptedCloudflareTerms)
        settings.setSelectedRouteId("auto-stealth-cn")
        val problems = mutableListOf<String>()
        for (fontScale in listOf("1.0", "2.0")) {
            shell("settings put system font_scale $fontScale")
            for (theme in AppTheme.entries) {
                settings.setTheme(theme)
                openApp()
                mode(MasterStop.FULL_SPEED).click()
                find(By.text("Cloudflare's terms"))
                problems += check("terms-${theme.name.lowercase()}-font$fontScale")
                assertTrue("The terms offer long screenshots", longScreenshotTargets() == 0)
                find(By.text("Not now")).click()
                find(By.text("Not protected"))
                scenario?.close()
            }
        }
        assertFalse(settings.current.hasAcceptedCloudflareTerms)

        openApp()
        mode(MasterStop.FULL_SPEED).click()
        find(By.text("Agree and connect")).click()
        waitUntil("the accepted terms") { settings.current.hasAcceptedCloudflareTerms }
        find(By.text("Couldn't connect"), 30_000)
        assertNull(device.findObject(By.textStartsWith("Protected")))
        OneVpnService.stop(app)
        assertTrue(problems.distinct().joinToString("\n", "\n"), problems.isEmpty())
    }

    /** Stopping after a failure used to crash the app when the next start was already on its way. */
    @Test
    fun startingAgainWhileAConnectionFailsNeverCrashes() {
        settings.setSelectedRouteId("tor-exit-de") // fails at once, because this build has no Tor engine
        openApp()
        repeat(60) { attempt ->
            OneVpnService.start(app, MasterStop.FULL_MASK)
            Thread.sleep((attempt % 20) * 10L)
        }
        OneVpnService.stop(app)
        find(By.text("Not protected"), 30_000)
        settings.setSelectedRouteId("auto-stealth-cn")
    }

    /** Compose closes the app when the screen changes while Android takes a long screenshot. */
    @Test
    fun noScreenOffersLongScreenshots() {
        openApp()
        openTab("Settings")
        assertTrue("The app offers long screenshots", longScreenshotTargets() == 0)

        openTab("Apps")
        expand("Advanced")
        scrollTo(By.textStartsWith("Add App")).click()
        find(By.text("Done"))
        assertTrue("The app picker offers long screenshots", longScreenshotTargets() == 0)
        find(By.text("Done")).click()

        openTab("Servers")
        find(By.desc("Import config")).click()
        find(By.textStartsWith("Paste text instead"))
        settle()
        assertTrue("The import sheet offers long screenshots", longScreenshotTargets() == 0)
        device.pressBack()
        device.wait(Until.gone(By.text("Import server config")), WAIT)

        openTab("Settings")
        assertTrue("This test would not notice long screenshots", longScreenshotTargets(allow = true) > 0)
    }

    @Test
    fun everySettingCanBeChanged() {
        openApp()
        openTab("Settings")
        expand("Advanced settings")
        val before = settings.current
        val toggles = listOf<Pair<String, (SettingsSnapshot) -> Boolean>>(
            "Block ads & pop-ups" to { it.blockAds },
            "Block trackers & analytics" to { it.blockTrackers },
            "Help connect on restricted networks" to { it.tlsFragmentation },
            "Reconnect on network change" to { it.autoHotSwap },
            "Future-proof encryption" to { it.postQuantum },
            "Hide traffic patterns" to { it.trafficPadding },
            "App-level kill switch" to { it.killSwitch },
        )
        for ((title, value) in toggles) {
            scrollTo(By.textStartsWith(title)).click()
            waitUntil(title) { value(settings.current) != value(before) }
        }
        scrollTo(By.textStartsWith(DNSProvider.QUAD9.displayName)).click()
        waitUntil("Quad9") { settings.current.dnsProvider == DNSProvider.QUAD9 }
        scrollToTop()
        scrollTo(By.text("New ID")).click()
        waitUntil("a new ID") { settings.current.anonymousId != before.anonymousId }
        scrollTo(By.text(AppTheme.DARK.displayName)).click()
        waitUntil("dark theme") { settings.current.theme == AppTheme.DARK }
    }

    @Test
    fun rulesAndServersCanBeAddedAndRemoved() {
        openApp()
        openTab("Apps")
        settings.setSplitMode(SplitTunnelMode.EXCLUDE)
        expand("Advanced")
        scrollTo(By.clazz("android.widget.EditText")).text = "not a site"
        scrollTo(By.text("Add")).click()
        scrollTo(By.textStartsWith("Enter a valid website"))
        scrollTo(By.clazz("android.widget.EditText")).text = "nas.example"
        scrollTo(By.text("Add")).click()
        waitUntil("the rule") { "nas.example" in settings.current.customRules }
        scrollTo(By.desc("Remove nas.example")).click()
        waitUntil("no rule") { "nas.example" !in settings.current.customRules }

        openTab("Servers")
        find(By.desc("Import config")).click()
        find(By.textStartsWith("Paste text instead")).click()
        find(By.clazz("android.widget.EditText")).text = "hy2://made-up@hy.example:8443#Test server"
        scrollTo(By.text("Add")).click()
        waitUntil("the server") { settings.current.customProfiles.any { it.name == "Test server" } }
        openTab("Servers")
        scrollTo(By.desc("Remove Test server")).click()
        find(By.text("Remove")).click()
        waitUntil("no server") { settings.current.customProfiles.isEmpty() }
    }

    @Test
    fun appLockHidesTheAppUntilUnlocked() {
        shell("locksettings set-pin 1234")
        try {
            settings.setBiometricLock(true)
            scenario = ActivityScenario.launch(MainActivity::class.java)
            // Android's own unlock prompt is in front of the app, and its keyboard in front of that.
            for (attempt in 1..3) {
                if (device.wait(Until.hasObject(By.text("One VPN Locked")), 3_000) == true) break
                device.pressBack()
            }
            find(By.text("One VPN Locked"))
            check("locked")
            assertNull("The locked app must not take taps", device.findObject(By.textStartsWith("Servers")))
            assertNull(device.findObject(By.desc(MasterStop.OFF.displayName)))
        } finally {
            shell("locksettings clear --old 1234")
        }
    }

    // Helpers

    private fun connected(route: String, stop: MasterStop) =
        ConnectionState.Connected(System.currentTimeMillis(), route, VPNProtocol.MASQUE, stop)

    private fun openApp() {
        scenario = ActivityScenario.launch(MainActivity::class.java)
        assertNotNull("The home screen did not open", device.wait(Until.findObject(By.desc(MasterStop.OFF.displayName)), WAIT))
    }

    private fun openTab(label: String) {
        // Other text can match too, and the tab bar is the lowest thing on the screen.
        val tab = device.wait(Until.findObjects(By.text(label)), WAIT)?.maxByOrNull { it.visibleBounds.top }
            ?: throw AssertionError("No $label tab")
        tab.click()
        device.waitForIdle()
    }

    private fun mode(stop: MasterStop): UiObject2 = find(By.desc(stop.displayName))

    private fun expand(title: String) {
        scrollTo(By.textStartsWith(title)).click()
        settle()
    }

    private fun find(selector: BySelector, wait: Long = WAIT): UiObject2 =
        device.wait(Until.findObject(selector), wait) ?: throw notFound(selector)

    private fun scrollTo(selector: BySelector): UiObject2 {
        settle()
        for (down in listOf(true, false, true)) {
            for (page in 1..40) {
                device.findObject(selector)?.let { return it }
                if (!scroll(down)) break
            }
        }
        throw notFound(selector)
    }

    private fun scrollToTop() {
        repeat(40) { if (!scroll(down = false)) return }
    }

    private fun scrollArea(): Rect? = device.findObjects(By.scrollable(true))
        .mapNotNull { runCatching { it.visibleBounds }.getOrNull() } // gone since it was found
        .maxByOrNull { it.height() * it.width() }

    /** Drags half a page, left of the controls. False once the page has stopped moving. */
    private fun scroll(down: Boolean): Boolean {
        if (scrollArea() == null) {
            // For a moment after a move, the slow emulator can report a page without its scrolling part.
            clearCache()
            device.wait(Until.hasObject(By.scrollable(true)), 3_000)
        }
        val area = scrollArea() ?: return false
        val x = area.left + area.width() / 10
        val before = screenContents()
        // The slow emulator loses some drags, so try again, a little higher each time.
        repeat(4) { attempt ->
            val low = Point(x, area.top + area.height() * (76 - 4 * attempt) / 100)
            val high = Point(x, area.top + area.height() * (26 - 4 * attempt) / 100)
            val (from, to) = if (down) low to high else high to low
            // Resting on the last point keeps the page from flying on.
            device.swipe(arrayOf(from, to, to), 25)
            scrolls += "${if (down) "down" else "up"} $from"
            // The emulator can take a second or more to draw the move and report it.
            val deadline = System.currentTimeMillis() + 1_500
            while (System.currentTimeMillis() < deadline) {
                settle()
                if (screenContents() != before) return true
            }
        }
        return false
    }

    /** Without this, positions from before a scroll can be reported again. */
    private fun clearCache() {
        if (Build.VERSION.SDK_INT >= 34) instrumentation.uiAutomation.clearCache()
    }

    private fun screenContents(): String {
        clearCache()
        return ByteArrayOutputStream().also { device.dumpWindowHierarchy(it) }.toString()
    }

    private fun notFound(selector: BySelector): AssertionError {
        val texts = device.findObjects(By.pkg(app.packageName)).mapNotNull {
            runCatching { it.text ?: it.contentDescription }.getOrNull()
        }
        shell("screencap -p $SCREENSHOTS/not-found-${System.currentTimeMillis()}.png")
        return AssertionError("Not found: $selector. On the screen (${device.currentPackageName}): $texts. Last drags: ${scrolls.takeLast(12)}")
    }

    private fun checkWhileScrolling(name: String): List<String> {
        val problems = mutableListOf<String>()
        for (page in 1..12) {
            problems += check("$name-$page")
            if (!scroll(down = true)) break
        }
        return problems
    }

    /** Screenshot plus the checks behind Google's Accessibility Scanner. */
    private fun check(name: String): List<String> {
        settle()
        shell("screencap -p $SCREENSHOTS/$name.png")
        val automation = instrumentation.uiAutomation
        val root = automation.rootInActiveWindow ?: return listOf("$name: no window")
        val hierarchy = AccessibilityHierarchyAndroid.newBuilder(root, app).build()
        val page = scrollArea()
        val parameters = Parameters().apply { putScreenCapture(BitmapImage(automation.takeScreenshot().copy(Bitmap.Config.ARGB_8888, false))) }
        return AccessibilityCheckPreset
            .getAccessibilityHierarchyChecksForPreset(AccessibilityCheckPreset.LATEST)
            .flatMap { check -> check.runCheckOnHierarchy(hierarchy, null, parameters) }
            .filter { it.type == AccessibilityCheckResultType.ERROR || it.type == AccessibilityCheckResultType.WARNING }
            .filterNot { isCutOff(it.element, page) || isDisabled(it.element) }
            .map { result ->
                val element = result.element
                val label = element?.contentDescription?.toString() ?: element?.text?.toString()
                "$name: ${result.sourceCheckClass.simpleName} \"$label\" ${element?.boundsInScreen}: " +
                    result.getMessage(Locale.ENGLISH)
            }
    }

    /** Half scrolled away at the edge of the page: it is checked whole on the next one. */
    private fun isCutOff(element: ViewHierarchyElement?, page: Rect?): Boolean {
        val bounds = element?.boundsInScreen ?: return false
        if (page == null || bounds.bottom <= page.top || bounds.top >= page.bottom) return false
        return bounds.top <= page.top || bounds.bottom >= page.bottom
    }

    /** Buttons that can't be used yet are meant to look faint, which WCAG allows. */
    private fun isDisabled(element: ViewHierarchyElement?): Boolean =
        generateSequence(element) { it.parentView }.any { !it.isEnabled }

    /** Asks every open window, as Android does, what could be scrolled for a long screenshot. */
    private fun longScreenshotTargets(allow: Boolean = false): Int {
        val targets = mutableListOf<ScrollCaptureTarget>()
        instrumentation.runOnMainSync {
            for (window in WindowInspector.getGlobalWindowViews()) {
                if (allow) allowLongScreenshots(window)
                val visible = Rect()
                if (window.getLocalVisibleRect(visible)) {
                    window.dispatchScrollCaptureSearch(visible, Point()) { targets += it }
                }
            }
        }
        return targets.size
    }

    private fun allowLongScreenshots(view: View) {
        view.scrollCaptureHint = View.SCROLL_CAPTURE_HINT_AUTO
        if (view is ViewGroup) for (i in 0 until view.childCount) allowLongScreenshots(view.getChildAt(i))
    }

    private fun publish(state: ConnectionState, stop: MasterStop) =
        instrumentation.runOnMainSync { OneVpnRuntime.publish(state, stop) }

    private fun waitUntil(what: String, condition: () -> Boolean) {
        val deadline = System.currentTimeMillis() + WAIT
        while (!condition()) {
            assertTrue("Timed out waiting for $what", System.currentTimeMillis() < deadline)
            Thread.sleep(50)
        }
        settle()
    }

    private fun settle() {
        device.waitForIdle()
        Thread.sleep(400)
    }

    private fun shell(command: String): String = ParcelFileDescriptor.AutoCloseInputStream(
        instrumentation.uiAutomation.executeShellCommand(command),
    ).bufferedReader().use { it.readText() }

    private companion object {
        const val WAIT = 10_000L
        const val SCREENSHOTS = "/data/local/tmp/onevpn-screens"
    }
}
