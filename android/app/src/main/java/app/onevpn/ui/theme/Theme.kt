package app.onevpn.ui.theme

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import app.onevpn.model.AppTheme
import app.onevpn.model.ConnectionVisualState

object OnePalette {
    val TealLight = Color(0xFF07707A)
    val TealDark = Color(0xFF40C7E0)
    val AccentGreenLight = Color(0xFF33C759)
    val AccentGreenDark = Color(0xFF30D158)
    val SpeedBlue = Color(0xFF0A85F5)
    val SpeedBlueBright = Color(0xFF24A8FC)
    val SpeedBlueDeep = Color(0xFF0A75EB)
    val DnsAmber = Color(0xFFFF9500)
    val DnsAmberDeep = Color(0xFFE07A0A)
    val DangerRed = Color(0xFFFF3B30)
    private val DangerTextLight = Color(0xFFC4160C)
    private val DangerTextDark = Color(0xFFFF8078)

    val LightGroupedBackground = Color(0xFFF2F4F7)
    val DarkBackground = Color(0xFF000000)

    fun teal(isDark: Boolean): Color = if (isDark) TealDark else TealLight

    fun dangerText(isDark: Boolean): Color = if (isDark) DangerTextDark else DangerTextLight

    fun accentGreen(isDark: Boolean): Color = if (isDark) AccentGreenDark else AccentGreenLight

    fun primaryText(isDark: Boolean): Color = if (isDark) Color(0xFFF5F7FA) else Color(0xFF101820)

    fun secondaryText(isDark: Boolean): Color = if (isDark) Color(0xFFA0AEB8) else Color(0xFF52606C)

    fun tertiaryText(isDark: Boolean): Color = if (isDark) Color(0xFF6B7885) else Color(0xFF8C9AA6)

    fun cardFill(isDark: Boolean): Color = if (isDark) Color(0xCC131A21) else Color(0xD9FFFFFF)

    fun subtleSurface(isDark: Boolean): Color = if (isDark) Color(0xFF1A232B) else Color(0xFFE9EFF4)

    fun dividerColor(isDark: Boolean): Color = if (isDark) Color(0x1FFFFFFF) else Color(0x14000000)

    fun glassBorderBrush(isDark: Boolean): Brush = Brush.linearGradient(
        colors = if (isDark) {
            listOf(Color(0x38FFFFFF), Color(0x0DFFFFFF))
        } else {
            listOf(Color(0xA6FFFFFF), Color(0x260A858F))
        },
    )

    fun ambientGradientBrush(isDark: Boolean, state: ConnectionVisualState): Brush {
        val colors = when {
            !isDark && state == ConnectionVisualState.CONNECTED -> listOf(
                Color(0xFFD6F5F0),
                Color(0xFFDEF2FA),
                LightGroupedBackground,
            )

            !isDark && state == ConnectionVisualState.CONNECTING -> listOf(
                Color(0xFFFCF0D9),
                Color(0xFFFAF5EB),
                LightGroupedBackground,
            )

            !isDark -> listOf(
                Color(0xFFE8F2F7),
                Color(0xFFEBEFFA),
                LightGroupedBackground,
            )

            isDark && state == ConnectionVisualState.CONNECTED -> listOf(
                Color(0xFF052926),
                Color(0xFF051A24),
                DarkBackground,
            )

            isDark && state == ConnectionVisualState.CONNECTING -> listOf(
                Color(0xFF291A08),
                Color(0xFF170F08),
                DarkBackground,
            )

            else -> listOf(
                Color(0xFF0A171F),
                Color(0xFF0A0D1A),
                DarkBackground,
            )
        }
        return Brush.verticalGradient(colors = colors)
    }
}

private val LightColorScheme = lightColorScheme(
    primary = OnePalette.TealLight,
    onPrimary = Color.White,
    secondary = OnePalette.SpeedBlue,
    onSecondary = Color.White,
    tertiary = OnePalette.AccentGreenLight,
    background = OnePalette.LightGroupedBackground,
    onBackground = Color(0xFF101820),
    surface = Color(0xFFFFFFFF),
    onSurface = Color(0xFF101820),
    surfaceVariant = Color(0xFFE9EFF4),
    onSurfaceVariant = Color(0xFF52606C),
    outline = Color(0xFFD0DCE4),
)

private val DarkColorScheme = darkColorScheme(
    primary = OnePalette.TealDark,
    onPrimary = Color(0xFF001F24),
    secondary = OnePalette.SpeedBlueBright,
    onSecondary = Color(0xFF001C3A),
    tertiary = OnePalette.AccentGreenDark,
    background = OnePalette.DarkBackground,
    onBackground = Color(0xFFF5F7FA),
    surface = Color(0xFF11181E),
    onSurface = Color(0xFFF5F7FA),
    surfaceVariant = Color(0xFF1A232B),
    onSurfaceVariant = Color(0xFFA0AEB8),
    outline = Color(0xFF2A3640),
)

@Composable
fun OneVpnTheme(
    appTheme: AppTheme,
    content: @Composable () -> Unit,
) {
    val isDark = appTheme == AppTheme.DARK
    MaterialTheme(
        colorScheme = if (isDark) DarkColorScheme else LightColorScheme,
        content = content,
    )
}

@Composable
fun GlassCard(
    isDark: Boolean,
    modifier: Modifier = Modifier,
    cornerRadius: Dp = 24.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    val shape = RoundedCornerShape(cornerRadius)
    Column(
        modifier = modifier
            .fillMaxWidth()
            .shadow(
                elevation = if (isDark) 6.dp else 10.dp,
                shape = shape,
                ambientColor = Color.Black.copy(alpha = if (isDark) 0.40f else 0.08f),
                spotColor = Color.Black.copy(alpha = if (isDark) 0.40f else 0.08f),
            )
            .clip(shape)
            .background(OnePalette.cardFill(isDark))
            .border(width = 0.8.dp, brush = OnePalette.glassBorderBrush(isDark), shape = shape),
        content = content,
    )
}

@Composable
fun GradientIconBadge(
    icon: ImageVector,
    topColor: Color,
    bottomColor: Color,
    modifier: Modifier = Modifier,
    size: Dp = 32.dp,
    iconSize: Dp = 17.dp,
    cornerRadius: Dp = 9.dp,
) {
    Box(
        modifier = modifier
            .size(size)
            .clip(RoundedCornerShape(cornerRadius))
            .background(Brush.linearGradient(colors = listOf(topColor, bottomColor))),
        contentAlignment = Alignment.Center,
    ) {
        Icon(
            imageVector = icon,
            contentDescription = null,
            tint = Color.White,
            modifier = Modifier.size(iconSize),
        )
    }
}

@Composable
fun OneSegmentedControl(
    options: List<String>,
    selectedIndex: Int,
    isDark: Boolean,
    onSelect: (Int) -> Unit,
    modifier: Modifier = Modifier,
) {
    val outerShape = RoundedCornerShape(14.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(outerShape)
            .background(OnePalette.subtleSurface(isDark))
            .padding(3.dp)
            .height(IntrinsicSize.Min)
            .selectableGroup(),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        options.forEachIndexed { index, label ->
            val selected = index == selectedIndex
            val bg by animateColorAsState(
                targetValue = when {
                    selected && isDark -> Color(0xFF28343F)
                    selected -> Color.White
                    else -> Color.Transparent
                },
                animationSpec = tween(durationMillis = 180),
                label = "segmentBg",
            )
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxHeight()
                    .heightIn(min = 48.dp)
                    .clip(RoundedCornerShape(11.dp))
                    .background(bg)
                    .selectable(selected = selected, role = Role.RadioButton) { onSelect(index) }
                    .padding(vertical = 8.dp, horizontal = 8.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = label,
                    textAlign = TextAlign.Center,
                    style = MaterialTheme.typography.labelLarge,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                    color = if (selected) {
                        OnePalette.primaryText(isDark)
                    } else {
                        OnePalette.secondaryText(isDark)
                    },
                )
            }
        }
    }
}

/** The row around it handles taps, so a screen reader reads the title and the state together. */
fun Modifier.toggleRow(checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit): Modifier =
    toggleable(value = checked, enabled = enabled, role = Role.Switch, onValueChange = onChange)

/** Only shows the state: put [toggleRow] on the row that holds it. */
@Composable
fun OneSwitch(
    checked: Boolean,
    isDark: Boolean,
    enabled: Boolean = true,
) {
    val activeGreen = OnePalette.accentGreen(isDark)
    Switch(
        checked = checked,
        onCheckedChange = null,
        enabled = enabled,
        colors = SwitchDefaults.colors(
            checkedThumbColor = Color.White,
            checkedTrackColor = activeGreen,
            checkedBorderColor = activeGreen,
            disabledCheckedThumbColor = Color.White.copy(alpha = 0.85f),
            disabledCheckedTrackColor = activeGreen.copy(alpha = 0.55f),
            uncheckedThumbColor = Color.White,
            uncheckedTrackColor = if (isDark) Color(0xFF2C3844) else Color(0xFFD2DCE4),
            uncheckedBorderColor = Color.Transparent,
        ),
    )
}
