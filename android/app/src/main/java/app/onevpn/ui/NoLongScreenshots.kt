package app.onevpn.ui

import android.os.Build
import android.view.View
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.platform.LocalView

/**
 * Turns off Android's long, scrolling screenshots of this window. Normal screenshots still work.
 *
 * Compose 1.7.6 closes the app when the screen changes while Android is taking one ("LayoutNode
 * should be attached to an owner"). Every window with something that scrolls needs this: the app
 * itself, and each dialog, sheet and menu.
 */
@Composable
fun NoLongScreenshots() {
    val view = LocalView.current
    DisposableEffect(view) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            // On the parent, because Compose's own view answers Android before its hint is read.
            (view.parent as? View)?.scrollCaptureHint = View.SCROLL_CAPTURE_HINT_EXCLUDE_DESCENDANTS
        }
        onDispose {}
    }
}
