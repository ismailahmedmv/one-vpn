package app.onevpn.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.absoluteOffset
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AcUnit
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Cloud
import androidx.compose.material.icons.rounded.DeviceHub
import androidx.compose.material.icons.rounded.VpnLock
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min as dpMin
import app.onevpn.data.ServerCatalog
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.ConnectionState
import app.onevpn.model.MasterStop
import app.onevpn.model.SplitTunnelMode
import app.onevpn.ui.theme.GlassCard
import app.onevpn.ui.theme.GradientIconBadge
import app.onevpn.ui.theme.OnePalette
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun HomeScreen(
    settings: SettingsSnapshot,
    catalog: ServerCatalog,
    connectionState: ConnectionState,
    currentStop: MasterStop,
    lastNonOffStop: MasterStop,
    isDark: Boolean,
    onSelectStop: (MasterStop) -> Unit,
    onOpenServers: () -> Unit,
    onOpenSplit: () -> Unit,
) {
    val activeRouteSubtitle = remember(settings.selectedRouteId, settings.customProfiles) {
        val custom = settings.customProfiles.firstOrNull { it.id == settings.selectedRouteId }
        if (custom != null) {
            custom.name
        } else {
            val node = catalog.route(settings.selectedRouteId) ?: catalog.servers.firstOrNull()
            node?.name ?: "Automatic"
        }
    }

    val statusDotColor = when (connectionState) {
        is ConnectionState.Disconnected -> OnePalette.tertiaryText(isDark)
        is ConnectionState.Connecting -> OnePalette.secondaryText(isDark)
        is ConnectionState.Connected -> stopAccentColor(currentStop, isDark)
        is ConnectionState.Error -> OnePalette.DangerRed
    }

    val statusTitle = when (connectionState) {
        is ConnectionState.Disconnected -> "Not protected"
        is ConnectionState.Connecting -> "Connecting…"
        is ConnectionState.Connected -> if (currentStop == MasterStop.DNS_ONLY) {
            "Safe DNS on"
        } else {
            "Protected · ${connectionState.routeName}"
        }
        is ConnectionState.Error -> if (connectionState.blocksInternet) {
            "Internet blocked"
        } else {
            "Couldn't connect"
        }
    }

    val stopHintText = when (currentStop) {
        MasterStop.OFF -> "Not protected."
        MasterStop.DNS_ONLY -> "Hides which sites you look up. Doesn't hide your IP."
        MasterStop.FULL_SPEED -> "Encrypts everything. Best speed."
        MasterStop.FULL_MASK -> "Also hides your location. Slower."
    }

    val statusSubtitle = when (connectionState) {
        is ConnectionState.Disconnected -> "Drag or tap a dot above"
        is ConnectionState.Connecting -> connectionState.message
        is ConnectionState.Connected -> stopHintText
        is ConnectionState.Error -> connectionState.message
    }

    val splitSummary = remember(settings.splitMode, settings.selectedAppPackages) {
        val count = settings.selectedAppPackages.size
        when (settings.splitMode) {
            SplitTunnelMode.EXCLUDE -> if (count == 0) {
                "All apps protected"
            } else {
                "$count ${if (count == 1) "app skips" else "apps skip"} the VPN"
            }
            SplitTunnelMode.INCLUDE -> if (count == 0) {
                "No apps selected"
            } else {
                "Only $count ${if (count == 1) "app" else "apps"} protected"
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(OnePalette.ambientGradientBrush(isDark, connectionState.visualState)),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 20.dp, vertical = 16.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            Text(
                text = "One VPN",
                style = MaterialTheme.typography.headlineLarge,
                fontWeight = FontWeight.Bold,
                color = OnePalette.primaryText(isDark),
                modifier = Modifier.padding(top = 4.dp).semantics { heading() },
            )

            // Unified Hero Glass Card: Cat's Cradle Loop + Status Readout
            GlassCard(
                isDark = isDark,
                cornerRadius = 30.dp,
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    CatsCradleSwitch(
                        currentStop = currentStop,
                        isConnected = connectionState is ConnectionState.Connected,
                        isDark = isDark,
                        onSelect = onSelectStop,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(250.dp),
                    )

                    Column(
                        modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite },
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(8.dp)
                                    .clip(CircleShape)
                                    .background(statusDotColor),
                            )
                            Text(
                                text = statusTitle,
                                style = MaterialTheme.typography.titleLarge,
                                fontWeight = FontWeight.SemiBold,
                                color = OnePalette.primaryText(isDark),
                                textAlign = TextAlign.Center,
                            )
                        }
                        Text(
                            text = statusSubtitle,
                            style = MaterialTheme.typography.bodyMedium,
                            color = OnePalette.secondaryText(isDark),
                            textAlign = TextAlign.Center,
                        )
                        if (connectionState is ConnectionState.Error) {
                            Spacer(modifier = Modifier.height(6.dp))
                            FilledTonalButton(onClick = { onSelectStop(lastNonOffStop) }) {
                                Text("Try again")
                            }
                        }
                    }
                }
            }

            // Simplified Location + Apps & exceptions rows
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                GlassCard(
                    isDark = isDark,
                    cornerRadius = 24.dp,
                    modifier = Modifier.clickable(onClick = onOpenServers),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        RouteBadgeForId(routeId = settings.selectedRouteId, size = 34)
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = "Location",
                                style = MaterialTheme.typography.bodySmall,
                                color = OnePalette.secondaryText(isDark),
                            )
                            Text(
                                text = activeRouteSubtitle,
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = OnePalette.primaryText(isDark),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Icon(
                            imageVector = Icons.Rounded.ChevronRight,
                            contentDescription = null,
                            tint = OnePalette.tertiaryText(isDark),
                        )
                    }
                }

                GlassCard(
                    isDark = isDark,
                    cornerRadius = 24.dp,
                    modifier = Modifier.clickable(onClick = onOpenSplit),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        // Large text puts the summary on its own line instead of cutting it off.
                        FlowRow(
                            modifier = Modifier.weight(1f),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = "Apps & exceptions",
                                style = MaterialTheme.typography.bodyLarge,
                                color = OnePalette.primaryText(isDark),
                                modifier = Modifier.padding(end = 12.dp),
                            )
                            Text(
                                text = splitSummary,
                                style = MaterialTheme.typography.bodyMedium,
                                color = OnePalette.secondaryText(isDark),
                            )
                        }
                        Spacer(modifier = Modifier.width(6.dp))
                        Icon(
                            imageVector = Icons.Rounded.ChevronRight,
                            contentDescription = null,
                            tint = OnePalette.tertiaryText(isDark),
                        )
                    }
                }
            }

            Spacer(modifier = Modifier.height(8.dp))
        }
    }
}

/**
 * Option 2 — Cat's Cradle Loop rubber-band switch.
 * 4 diamond finger-dots: Off (left), Safe DNS (top), Fast (right), Private (bottom).
 * Drag across dots or tap any dot to wrap the closed elastic band around 1–4 dots.
 */
@Composable
private fun CatsCradleSwitch(
    currentStop: MasterStop,
    isConnected: Boolean,
    isDark: Boolean,
    onSelect: (MasterStop) -> Unit,
    modifier: Modifier = Modifier,
) {
    val haptic = LocalHapticFeedback.current
    val latestStop by rememberUpdatedState(currentStop)
    val latestOnSelect by rememberUpdatedState(onSelect)

    var dragIndex by remember { mutableStateOf<Int?>(null) }
    var dragPos by remember { mutableStateOf<Offset?>(null) }
    var twangTrigger by remember { mutableIntStateOf(0) }
    var twangAmp by remember { mutableFloatStateOf(0f) }
    var twangPhase by remember { mutableFloatStateOf(0f) }

    val previewIndex = dragIndex ?: currentStop.index
    val activeStop = MasterStop.fromIndex(previewIndex)
    val activeColor by animateColorAsState(
        targetValue = stopAccentColor(activeStop, isDark),
        animationSpec = tween(220),
        label = "cradleColor",
    )

    // Smooth traveling packet dot when wrapped around >= 2 dots
    val infinite = rememberInfiniteTransition(label = "cradlePulse")
    val pulse by infinite.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1500, easing = LinearEasing),
            repeatMode = RepeatMode.Restart,
        ),
        label = "pulseT",
    )

    // Damped springy twang vibration on snap
    LaunchedEffect(twangTrigger) {
        if (twangTrigger == 0) return@LaunchedEffect
        twangAmp = 14f
        twangPhase = 0f
        var lastNs = withFrameNanos { it }
        while (twangAmp > 0.25f) {
            val nowNs = withFrameNanos { it }
            val dt = ((nowNs - lastNs) / 1_000_000_000f).coerceIn(0f, 0.05f)
            lastNs = nowNs
            twangPhase += dt * 34f
            twangAmp *= 0.08f.pow(dt)
        }
        twangAmp = 0f
    }

    val cardFill = OnePalette.cardFill(isDark)
    val guideColor = OnePalette.primaryText(isDark).copy(alpha = if (isDark) 0.14f else 0.12f)
    val mutedColor = OnePalette.tertiaryText(isDark)
    val primaryText = OnePalette.primaryText(isDark)
    val secondaryText = OnePalette.secondaryText(isDark)

    BoxWithConstraints(modifier = modifier) {
        val rxDp = dpMin(110.dp, maxWidth * 0.34f)
        val ryDp = dpMin(84.dp, maxHeight * 0.34f)
        val cxDp = maxWidth / 2
        val cyDp = maxHeight / 2

        val dotOffsetsDp = listOf(
            (cxDp - rxDp) to cyDp, // 0: Off
            cxDp to (cyDp - ryDp), // 1: Safe DNS
            (cxDp + rxDp) to cyDp, // 2: Fast
            cxDp to (cyDp + ryDp), // 3: Private
        )

        Canvas(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(Unit) {
                    fun dotPositions(): List<Offset> {
                        val w = size.width.toFloat()
                        val h = size.height.toFloat()
                        val cx = w / 2f
                        val cy = h / 2f
                        val rx = min(110.dp.toPx(), w * 0.34f)
                        val ry = min(84.dp.toPx(), h * 0.34f)
                        return listOf(
                            Offset(cx - rx, cy), // 0: Off
                            Offset(cx, cy - ry), // 1: Safe DNS
                            Offset(cx + rx, cy), // 2: Fast
                            Offset(cx, cy + ry), // 3: Private
                        )
                    }

                    awaitEachGesture {
                        val down = awaitFirstDown(requireUnconsumed = false)
                        val dots = dotPositions()
                        val hitRadius = 46.dp.toPx()
                        var startIdx: Int? = null
                        var minDist = Float.MAX_VALUE
                        dots.forEachIndexed { idx, pt ->
                            val d = hypot(down.position.x - pt.x, down.position.y - pt.y)
                            if (d < hitRadius && d < minDist) {
                                minDist = d
                                startIdx = idx
                            }
                        }

                        // Let page scrolling work when touching empty space outside dots
                        val initialHit = startIdx ?: return@awaitEachGesture

                        var cancelled = false
                        dragIndex = initialHit
                        dragPos = down.position
                        if (initialHit != latestStop.index) {
                            haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                            twangTrigger++
                        }

                        try {
                            while (true) {
                                val event = awaitPointerEvent()
                                val change = event.changes.firstOrNull { it.id == down.id }
                                if (change == null || change.isConsumed) {
                                    cancelled = true
                                    break
                                }
                                if (!change.pressed) {
                                    change.consume()
                                    break
                                }
                                dragPos = change.position
                                dots.forEachIndexed { idx, pt ->
                                    val d = hypot(change.position.x - pt.x, change.position.y - pt.y)
                                    if (d < 40.dp.toPx() && idx != dragIndex) {
                                        dragIndex = idx
                                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                        twangTrigger++
                                    }
                                }
                                change.consume()
                            }

                            val target = dragIndex
                            if (!cancelled && target != null && target != latestStop.index) {
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                twangTrigger++
                                latestOnSelect(MasterStop.fromIndex(target))
                            }
                        } finally {
                            dragIndex = null
                            dragPos = null
                        }
                    }
                },
        ) {
            val w = size.width
            val h = size.height
            val cx = w / 2f
            val cy = h / 2f
            val rx = min(110.dp.toPx(), w * 0.34f)
            val ry = min(84.dp.toPx(), h * 0.34f)
            val dots = listOf(
                Offset(cx - rx, cy),
                Offset(cx, cy - ry),
                Offset(cx + rx, cy),
                Offset(cx, cy + ry),
            )
            val vib = (sin(twangPhase) * twangAmp).dp.toPx() * 0.65f

            // Subtle dashed diamond guide outline
            val guidePath = Path().apply {
                moveTo(dots[0].x, dots[0].y)
                lineTo(dots[1].x, dots[1].y)
                lineTo(dots[2].x, dots[2].y)
                lineTo(dots[3].x, dots[3].y)
                close()
            }
            drawPath(
                path = guidePath,
                color = guideColor,
                style = Stroke(
                    width = 1.6.dp.toPx(),
                    pathEffect = PathEffect.dashPathEffect(floatArrayOf(10f, 12f), 0f),
                ),
            )

            // Active wrapped elastic band
            val activePts = dots.subList(0, previewIndex + 1)
            if (activePts.size == 1) {
                drawCircle(
                    color = activeColor,
                    radius = (20.dp.toPx() + vib * 0.35f).coerceAtLeast(14.dp.toPx()),
                    center = activePts[0],
                    style = Stroke(width = 4.5.dp.toPx()),
                )
            } else {
                if (activePts.size >= 3) {
                    val fillPath = Path().apply {
                        moveTo(activePts[0].x, activePts[0].y)
                        for (i in 1 until activePts.size) {
                            lineTo(activePts[i].x, activePts[i].y)
                        }
                        close()
                    }
                    drawPath(
                        path = fillPath,
                        color = activeColor.copy(alpha = if (activePts.size == 4) 0.16f else 0.13f),
                    )
                }

                val bandWidth = when (activePts.size) {
                    2 -> 4.8.dp.toPx()
                    3 -> 4.2.dp.toPx()
                    else -> 3.6.dp.toPx()
                }
                for (i in activePts.indices) {
                    val a = activePts[i]
                    val b = activePts[(i + 1) % activePts.size]
                    val dx = b.x - a.x
                    val dy = b.y - a.y
                    val len = hypot(dx, dy).coerceAtLeast(1f)
                    val nx = -dy / len
                    val ny = dx / len
                    val sag = if (activePts.size == 2) {
                        // Two dots reverse direction on return strand, so same positive sag bows both apart
                        9.dp.toPx() + vib * (if (i == 0) 1f else -1f)
                    } else {
                        vib * (if (i % 2 == 0) 1f else -1f)
                    }
                    val mx = (a.x + b.x) / 2f + nx * sag
                    val my = (a.y + b.y) / 2f + ny * sag
                    val strand = Path().apply {
                        moveTo(a.x, a.y)
                        quadraticTo(mx, my, b.x, b.y)
                    }
                    drawPath(
                        path = strand,
                        color = activeColor.copy(alpha = 0.92f),
                        style = Stroke(width = bandWidth, cap = StrokeCap.Round),
                    )
                }

                // Animated packet dot glides smoothly around the wrapped band only when connected
                if (isConnected) {
                    val segFloat = pulse * activePts.size
                    val segIdx = floor(segFloat).toInt() % activePts.size
                    val segT = segFloat - floor(segFloat)
                    val pa = activePts[segIdx]
                    val pb = activePts[(segIdx + 1) % activePts.size]
                    val px = pa.x + (pb.x - pa.x) * segT
                    val py = pa.y + (pb.y - pa.y) * segT
                    drawCircle(
                        color = activeColor,
                        radius = 4.6.dp.toPx(),
                        center = Offset(px, py),
                    )
                }
            }

            // Live 2-strand elastic pull preview while dragging (matches iOS)
            val currentDrag = dragPos
            if (dragIndex != null && currentDrag != null) {
                val first = activePts.first()
                val last = activePts.last()
                val pullPath = Path().apply {
                    moveTo(last.x, last.y)
                    quadraticTo(
                        (last.x + currentDrag.x) / 2f,
                        (last.y + currentDrag.y) / 2f + 5.dp.toPx(),
                        currentDrag.x,
                        currentDrag.y,
                    )
                    moveTo(currentDrag.x, currentDrag.y)
                    quadraticTo(
                        (currentDrag.x + first.x) / 2f,
                        (currentDrag.y + first.y) / 2f + 5.dp.toPx(),
                        first.x,
                        first.y,
                    )
                }
                drawPath(
                    path = pullPath,
                    color = activeColor.copy(alpha = 0.42f),
                    style = Stroke(width = 2.6.dp.toPx(), cap = StrokeCap.Round),
                )
            }

            // Finger dots
            dots.forEachIndexed { idx, pt ->
                val isActive = idx <= previewIndex
                val isSelected = idx == previewIndex
                drawCircle(
                    color = cardFill,
                    radius = 12.dp.toPx(),
                    center = pt,
                )
                drawCircle(
                    color = if (isActive) activeColor else guideColor,
                    radius = 12.dp.toPx(),
                    center = pt,
                    style = Stroke(width = if (isSelected) 3.dp.toPx() else 2.dp.toPx()),
                )
                drawCircle(
                    color = if (isActive) activeColor else mutedColor,
                    radius = if (isSelected) 5.8.dp.toPx() else 3.4.dp.toPx(),
                    center = pt,
                )
            }
        }

        // Accessibility radio buttons centered on each dot (48dp touch targets)
        Box(
            modifier = Modifier
                .fillMaxSize()
                .selectableGroup(),
        ) {
            val touchHalf = 24.dp
            MasterStop.entries.forEach { stop ->
                val (dx, dy) = dotOffsetsDp[stop.index]
                Box(
                    modifier = Modifier
                        .absoluteOffset(x = dx - touchHalf, y = dy - touchHalf)
                        .size(48.dp)
                        .semantics {
                            role = Role.RadioButton
                            selected = stop == currentStop
                            contentDescription = stop.displayName
                            onClick {
                                latestOnSelect(stop)
                                true
                            }
                        },
                )
            }
        }

        // Crisp native labels positioned cleanly next to each diamond dot (RTL-safe, hidden from a11y)
        val labelColor: (Int) -> Color = { idx ->
            if (idx <= previewIndex) primaryText else secondaryText
        }
        val labelWeight: (Int) -> FontWeight = { idx ->
            if (idx == previewIndex) FontWeight.Bold else FontWeight.Medium
        }

        val labelWidth = 76.dp
        val halfLabel = labelWidth / 2
        val sideLabelOffsetY = 20.dp

        Text(
            text = MasterStop.DNS_ONLY.shortLabel,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = labelWeight(1),
            color = labelColor(1),
            textAlign = TextAlign.Center,
            modifier = Modifier
                .width(labelWidth)
                .absoluteOffset(x = dotOffsetsDp[1].first - halfLabel, y = dotOffsetsDp[1].second - 36.dp)
                .clearAndSetSemantics {},
        )
        Text(
            text = MasterStop.FULL_MASK.shortLabel,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = labelWeight(3),
            color = labelColor(3),
            textAlign = TextAlign.Center,
            modifier = Modifier
                .width(labelWidth)
                .absoluteOffset(x = dotOffsetsDp[3].first - halfLabel, y = dotOffsetsDp[3].second + 20.dp)
                .clearAndSetSemantics {},
        )
        Text(
            text = MasterStop.OFF.shortLabel,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = labelWeight(0),
            color = labelColor(0),
            textAlign = TextAlign.Center,
            modifier = Modifier
                .width(labelWidth)
                .absoluteOffset(x = dotOffsetsDp[0].first - halfLabel, y = dotOffsetsDp[0].second + sideLabelOffsetY)
                .clearAndSetSemantics {},
        )
        Text(
            text = MasterStop.FULL_SPEED.shortLabel,
            style = MaterialTheme.typography.labelMedium,
            fontWeight = labelWeight(2),
            color = labelColor(2),
            textAlign = TextAlign.Center,
            modifier = Modifier
                .width(labelWidth)
                .absoluteOffset(x = dotOffsetsDp[2].first - halfLabel, y = dotOffsetsDp[2].second + sideLabelOffsetY)
                .clearAndSetSemantics {},
        )
    }
}

fun stopAccentColor(stop: MasterStop, isDark: Boolean): Color = when (stop) {
    MasterStop.OFF -> OnePalette.tertiaryText(isDark)
    MasterStop.DNS_ONLY -> OnePalette.DnsAmber
    MasterStop.FULL_SPEED -> OnePalette.SpeedBlue
    MasterStop.FULL_MASK -> OnePalette.teal(isDark)
}

@Composable
fun RouteBadgeForId(routeId: String, size: Int = 32) {
    val (top, bottom, icon) = when (routeId) {
        "hybrid-warp-tor" -> Triple(Color(0xFF26B3C4), Color(0xFF7D7AFF), Icons.Rounded.DeviceHub)
        "cf-warp-masque" -> Triple(Color(0xFFFFB340), Color(0xFFFF7A00), Icons.Rounded.Cloud)
        "tor-webtunnel-cn" -> Triple(Color(0xFF7D7AFF), Color(0xFF4A47C2), Icons.Rounded.VpnLock)
        "tor-snowflake-cn" -> Triple(Color(0xFF59C7FA), Color(0xFF007AFF), Icons.Rounded.AcUnit)
        else -> Triple(Color(0xFF26B3C4), Color(0xFF0A7A85), Icons.Rounded.AutoAwesome)
    }
    GradientIconBadge(
        icon = icon,
        topColor = top,
        bottomColor = bottom,
        size = size.dp,
        iconSize = (size * 0.52f).dp,
        cornerRadius = (size * 0.28f).dp,
    )
}
