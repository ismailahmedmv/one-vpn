package app.onevpn.ui

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Shield
import androidx.compose.material.icons.rounded.AcUnit
import androidx.compose.material.icons.rounded.AutoAwesome
import androidx.compose.material.icons.rounded.Bolt
import androidx.compose.material.icons.rounded.ChevronRight
import androidx.compose.material.icons.rounded.Cloud
import androidx.compose.material.icons.rounded.DeviceHub
import androidx.compose.material.icons.rounded.Dns
import androidx.compose.material.icons.rounded.PowerSettingsNew
import androidx.compose.material.icons.rounded.Security
import androidx.compose.material.icons.rounded.VerifiedUser
import androidx.compose.material.icons.rounded.VpnLock
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import app.onevpn.data.ServerCatalog
import app.onevpn.data.SettingsSnapshot
import app.onevpn.model.ConnectionState
import app.onevpn.model.ConnectionVisualState
import app.onevpn.model.MasterStop
import app.onevpn.model.SplitTunnelMode
import app.onevpn.ui.theme.GlassCard
import app.onevpn.ui.theme.GradientIconBadge
import app.onevpn.ui.theme.OnePalette
import kotlin.math.roundToInt

@Composable
fun HomeScreen(
    settings: SettingsSnapshot,
    catalog: ServerCatalog,
    connectionState: ConnectionState,
    currentStop: MasterStop,
    isDark: Boolean,
    onSelectStop: (MasterStop) -> Unit,
    onOpenServers: () -> Unit,
    onOpenSplit: () -> Unit,
) {
    val activeRouteTitle = remember(settings.selectedRouteId, settings.customProfiles, settings.multiHop, settings.routingProfile, settings.tunnelMode) {
        val custom = settings.customProfiles.firstOrNull { it.id == settings.selectedRouteId }
        val base = custom?.name
            ?: catalog.route(settings.selectedRouteId)?.name
            ?: catalog.servers.firstOrNull()?.name
            ?: "Automatic"
        if (settings.effectiveMultiHop) "Multi-Hop · $base" else base
    }
    val activeRouteSubtitle = remember(settings.selectedRouteId, settings.customProfiles) {
        val custom = settings.customProfiles.firstOrNull { it.id == settings.selectedRouteId }
        if (custom != null) {
            "${custom.vpnProtocol.displayName} · Custom profile"
        } else {
            val node = catalog.route(settings.selectedRouteId) ?: catalog.servers.firstOrNull()
            node?.city ?: "Zero-server free · Full Speed / Full Mask"
        }
    }

    val statusDotColor = stopAccentColor(currentStop, isDark)
    val relayLabel = when {
        currentStop == MasterStop.DNS_ONLY -> settings.dnsProvider.shortLabel
        settings.selectedRouteId == "cf-warp-masque" -> "Edge"
        else -> "Relay"
    }

    val statusTitle = when (connectionState) {
        is ConnectionState.Disconnected -> "Standby"
        is ConnectionState.Connecting -> "Connecting…"
        is ConnectionState.Connected -> when (currentStop) {
            MasterStop.DNS_ONLY -> "DNS Protected"
            MasterStop.FULL_SPEED -> "Full Speed"
            MasterStop.FULL_MASK -> "Full Mask"
            MasterStop.OFF -> "Standby"
        }

        is ConnectionState.Error -> "Connection Error"
    }

    val statusSubtitle = when (connectionState) {
        is ConnectionState.Disconnected -> "Slide or tap to lock into any of the 4 modes"
        is ConnectionState.Connecting -> connectionState.message
        is ConnectionState.Connected -> {
            if (currentStop == MasterStop.DNS_ONLY) {
                "${connectionState.routeName} · Encrypted DoH"
            } else {
                "${connectionState.routeName} · ${connectionState.protocolUsed.displayName}"
            }
        }

        is ConnectionState.Error -> connectionState.message
    }

    val stopHintText = when (currentStop) {
        MasterStop.OFF -> "Off · All traffic uses your normal network"
        MasterStop.DNS_ONLY -> "DNS Only · Encrypted ${settings.dnsProvider.shortLabel} queries only"
        MasterStop.FULL_SPEED -> "Full Speed · Fastest direct encrypted tunnel"
        MasterStop.FULL_MASK -> "Full Mask · Obfuscated transport & regional direct rules"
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
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            // Top Header + Live Mode Capsule
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = "One VPN",
                    style = MaterialTheme.typography.headlineLarge,
                    fontWeight = FontWeight.Bold,
                    color = OnePalette.primaryText(isDark),
                )
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(OnePalette.cardFill(isDark))
                        .border(0.8.dp, OnePalette.glassBorderBrush(isDark), CircleShape)
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(7.dp)
                            .clip(CircleShape)
                            .background(statusDotColor),
                    )
                    Text(
                        text = currentStop.displayName,
                        style = MaterialTheme.typography.labelMedium,
                        fontWeight = FontWeight.SemiBold,
                        color = OnePalette.primaryText(isDark),
                    )
                }
            }

            // Atmospheric Route Arc Stage + Calm Status Readout
            GlassCard(
                isDark = isDark,
                cornerRadius = 30.dp,
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 22.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    RouteTopologyBanner(
                        stop = currentStop,
                        visualState = connectionState.visualState,
                        relayLabel = relayLabel,
                        isDark = isDark,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(122.dp),
                    )

                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(4.dp),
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
                            )
                        }
                        Text(
                            text = statusSubtitle,
                            style = MaterialTheme.typography.bodyMedium,
                            color = OnePalette.secondaryText(isDark),
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            }

            // Signature 4-Detent Horizontal Master Switch (Off · DNS · Speed · Mask)
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                FourStateMasterSwitch(
                    currentStop = currentStop,
                    isDark = isDark,
                    onSelect = onSelectStop,
                )
                Text(
                    text = stopHintText,
                    style = MaterialTheme.typography.bodySmall,
                    color = OnePalette.secondaryText(isDark),
                    textAlign = TextAlign.Center,
                    modifier = Modifier.padding(horizontal = 12.dp),
                )
            }

            // Floating Route Row + Split Tunneling Row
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
                                text = activeRouteTitle,
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold,
                                color = OnePalette.primaryText(isDark),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = activeRouteSubtitle,
                                style = MaterialTheme.typography.bodySmall,
                                color = OnePalette.secondaryText(isDark),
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
                        Text(
                            text = "Split Tunneling",
                            style = MaterialTheme.typography.bodyLarge,
                            color = OnePalette.primaryText(isDark),
                        )
                        Spacer(modifier = Modifier.weight(1f))
                        val modeLabel = if (settings.splitMode == SplitTunnelMode.EXCLUDE) "Exclude" else "Include"
                        val count = settings.selectedAppPackages.size
                        Text(
                            text = "$modeLabel · $count ${if (count == 1) "app" else "apps"}",
                            style = MaterialTheme.typography.bodyMedium,
                            color = OnePalette.secondaryText(isDark),
                        )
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

@Composable
private fun RouteTopologyBanner(
    stop: MasterStop,
    visualState: ConnectionVisualState,
    relayLabel: String,
    isDark: Boolean,
    modifier: Modifier = Modifier,
) {
    val activeColor by animateColorAsState(
        targetValue = stopAccentColor(stop, isDark),
        animationSpec = tween(250),
        label = "arcColor",
    )
    val baseLineColor = OnePalette.primaryText(isDark).copy(alpha = 0.08f)
    val ringColor = OnePalette.primaryText(isDark).copy(alpha = 0.06f)
    val deviceDotColor = OnePalette.primaryText(isDark).copy(alpha = 0.72f)
    val shieldBg = if (isDark) Color(0xFF162028) else Color(0xF0FFFFFF)

    Box(modifier = modifier) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val w = size.width
            val left = Offset(44.dp.toPx(), 78.dp.toPx())
            val right = Offset(w - 44.dp.toPx(), 78.dp.toPx())
            val control = Offset(w / 2f, 4.dp.toPx())

            drawLine(
                color = baseLineColor,
                start = Offset(16.dp.toPx(), 82.dp.toPx()),
                end = Offset(w - 16.dp.toPx(), 82.dp.toPx()),
                strokeWidth = 1.dp.toPx(),
            )

            drawOval(
                color = ringColor,
                topLeft = Offset(w * 0.14f, 18.dp.toPx()),
                size = Size(w * 0.72f, 130.dp.toPx()),
                style = Stroke(width = 1.dp.toPx()),
            )

            val arcPath = Path().apply {
                moveTo(left.x, left.y)
                quadraticTo(control.x, control.y, right.x, right.y)
            }
            val dashEffect = if (stop == MasterStop.OFF) {
                null
            } else {
                PathEffect.dashPathEffect(floatArrayOf(14f, 12f), 0f)
            }
            drawPath(
                path = arcPath,
                color = activeColor,
                style = Stroke(
                    width = if (stop == MasterStop.OFF) 2.dp.toPx() else 2.8.dp.toPx(),
                    cap = StrokeCap.Round,
                    pathEffect = dashEffect,
                ),
            )

            drawCircle(color = deviceDotColor, radius = 5.dp.toPx(), center = left)
            drawCircle(color = activeColor, radius = 5.dp.toPx(), center = right)
        }

        // Midpoint shield badge on the quadratic Bezier midpoint (t=0.5 -> y = 0.25*78 + 0.5*4 + 0.25*78 = 41dp)
        Box(
            modifier = Modifier
                .align(Alignment.TopCenter)
                .padding(top = 27.dp)
                .size(30.dp)
                .clip(CircleShape)
                .background(shieldBg)
                .border(1.dp, activeColor.copy(alpha = 0.55f), CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Icon(
                imageVector = if (visualState == ConnectionVisualState.CONNECTED) {
                    Icons.Rounded.VerifiedUser
                } else {
                    Icons.Outlined.Shield
                },
                contentDescription = null,
                tint = if (stop == MasterStop.OFF) OnePalette.secondaryText(isDark) else activeColor,
                modifier = Modifier.size(16.dp),
            )
        }

        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 18.dp, vertical = 4.dp),
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = "Android",
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.Medium,
                color = OnePalette.secondaryText(isDark),
            )
            Text(
                text = relayLabel,
                style = MaterialTheme.typography.labelSmall,
                fontWeight = FontWeight.Medium,
                color = OnePalette.secondaryText(isDark),
            )
        }
    }
}

/**
 * 4-Detent Horizontal Master Switch snapping crisply across
 * Off (0), DNS (1), Speed (2), and Mask (3) via tap or horizontal drag.
 */
@Composable
private fun FourStateMasterSwitch(
    currentStop: MasterStop,
    isDark: Boolean,
    onSelect: (MasterStop) -> Unit,
) {
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current
    val trackHeight = 84.dp
    val inset = 6.dp
    val insetPx = with(density) { inset.toPx() }

    var isDragging by remember { mutableStateOf(false) }
    var dragOffsetPx by remember { mutableFloatStateOf(0f) }

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxWidth()
            .height(trackHeight)
            .shadow(
                elevation = if (isDark) 6.dp else 10.dp,
                shape = RoundedCornerShape(26.dp),
                ambientColor = Color.Black.copy(alpha = if (isDark) 0.40f else 0.08f),
                spotColor = Color.Black.copy(alpha = if (isDark) 0.40f else 0.08f),
            )
            .clip(RoundedCornerShape(26.dp))
            .background(OnePalette.cardFill(isDark))
            .border(0.8.dp, OnePalette.glassBorderBrush(isDark), RoundedCornerShape(26.dp)),
    ) {
        val totalWidthPx = with(density) { maxWidth.toPx() }
        val innerWidthPx = (totalWidthPx - insetPx * 2f).coerceAtLeast(1f)
        val segmentWidthPx = innerWidthPx / 4f
        val segmentWidthDp = with(density) { segmentWidthPx.toDp() }
        val maxOffsetPx = segmentWidthPx * 3f
        val restOffsetPx = segmentWidthPx * currentStop.index

        val animatedRestPx by animateFloatAsState(
            targetValue = restOffsetPx,
            animationSpec = spring(
                dampingRatio = 0.78f,
                stiffness = Spring.StiffnessMedium,
            ),
            label = "masterThumbOffset",
        )

        val liveOffsetPx = if (isDragging) {
            (restOffsetPx + dragOffsetPx).coerceIn(0f, maxOffsetPx)
        } else {
            animatedRestPx
        }
        val activeIndex = if (isDragging) {
            (liveOffsetPx / segmentWidthPx).roundToInt().coerceIn(0, 3)
        } else {
            currentStop.index
        }
        val activeStop = MasterStop.fromIndex(activeIndex)

        Box(
            modifier = Modifier
                .fillMaxSize()
                .pointerInput(currentStop, segmentWidthPx) {
                    detectHorizontalDragGestures(
                        onDragStart = {
                            isDragging = true
                            dragOffsetPx = 0f
                        },
                        onHorizontalDrag = { _, dragAmount ->
                            dragOffsetPx += dragAmount
                        },
                        onDragCancel = {
                            isDragging = false
                            dragOffsetPx = 0f
                        },
                        onDragEnd = {
                            val finalX = (restOffsetPx + dragOffsetPx).coerceIn(0f, maxOffsetPx)
                            val targetIdx = (finalX / segmentWidthPx).roundToInt().coerceIn(0, 3)
                            isDragging = false
                            dragOffsetPx = 0f
                            val target = MasterStop.fromIndex(targetIdx)
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            onSelect(target)
                        },
                    )
                },
        ) {
            // Raised magnetic thumb locking onto the active detent
            Box(
                modifier = Modifier
                    .offset { IntOffset((insetPx + liveOffsetPx).roundToInt(), insetPx.roundToInt()) }
                    .width(segmentWidthDp)
                    .height(trackHeight - inset * 2)
                    .shadow(
                        elevation = 8.dp,
                        shape = RoundedCornerShape(20.dp),
                        ambientColor = thumbShadowColor(activeStop, isDark),
                        spotColor = thumbShadowColor(activeStop, isDark),
                    )
                    .clip(RoundedCornerShape(20.dp))
                    .background(thumbBrush(activeStop, isDark))
                    .border(
                        width = 0.8.dp,
                        brush = Brush.verticalGradient(
                            colors = listOf(Color.White.copy(alpha = 0.65f), Color.White.copy(alpha = 0.12f)),
                        ),
                        shape = RoundedCornerShape(20.dp),
                    ),
            )

            // 4 interactive detent stop buttons
            Row(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(horizontal = inset),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                for (stop in MasterStop.entries) {
                    val selected = stop.index == activeIndex
                    val labelColor = when {
                        !selected -> OnePalette.secondaryText(isDark)
                        stop == MasterStop.OFF -> OnePalette.primaryText(isDark)
                        else -> Color.White
                    }
                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .clickable(
                                interactionSource = remember { MutableInteractionSource() },
                                indication = null,
                            ) {
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                onSelect(stop)
                            },
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.Center,
                    ) {
                        Icon(
                            imageVector = stopIcon(stop),
                            contentDescription = stop.displayName,
                            tint = labelColor,
                            modifier = Modifier.size(20.dp),
                        )
                        Spacer(modifier = Modifier.height(4.dp))
                        Text(
                            text = stop.shortLabel,
                            style = MaterialTheme.typography.labelSmall,
                            fontWeight = FontWeight.SemiBold,
                            color = labelColor,
                        )
                    }
                }
            }
        }
    }
}

fun stopAccentColor(stop: MasterStop, isDark: Boolean): Color = when (stop) {
    MasterStop.OFF -> OnePalette.tertiaryText(isDark)
    MasterStop.DNS_ONLY -> OnePalette.DnsAmber
    MasterStop.FULL_SPEED -> OnePalette.SpeedBlue
    MasterStop.FULL_MASK -> OnePalette.teal(isDark)
}

private fun stopIcon(stop: MasterStop): ImageVector = when (stop) {
    MasterStop.OFF -> Icons.Rounded.PowerSettingsNew
    MasterStop.DNS_ONLY -> Icons.Rounded.Dns
    MasterStop.FULL_SPEED -> Icons.Rounded.Bolt
    MasterStop.FULL_MASK -> Icons.Rounded.Security
}

private fun thumbBrush(stop: MasterStop, isDark: Boolean): Brush = when (stop) {
    MasterStop.OFF -> Brush.verticalGradient(
        colors = if (isDark) {
            listOf(Color(0x3DFFFFFF), Color(0x1AFFFFFF))
        } else {
            listOf(Color.White, Color(0xFFF0F7FC))
        },
    )

    MasterStop.DNS_ONLY -> Brush.linearGradient(
        colors = listOf(OnePalette.DnsAmber, OnePalette.DnsAmberDeep),
    )

    MasterStop.FULL_SPEED -> Brush.linearGradient(
        colors = listOf(OnePalette.SpeedBlueBright, OnePalette.SpeedBlueDeep),
    )

    MasterStop.FULL_MASK -> Brush.linearGradient(
        colors = listOf(OnePalette.teal(isDark), OnePalette.accentGreen(isDark)),
    )
}

private fun thumbShadowColor(stop: MasterStop, isDark: Boolean): Color = when (stop) {
    MasterStop.OFF -> Color.Black.copy(alpha = if (isDark) 0.36f else 0.14f)
    MasterStop.DNS_ONLY -> OnePalette.DnsAmber.copy(alpha = 0.40f)
    MasterStop.FULL_SPEED -> OnePalette.SpeedBlueDeep.copy(alpha = 0.40f)
    MasterStop.FULL_MASK -> OnePalette.teal(isDark).copy(alpha = 0.42f)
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
