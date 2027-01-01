package com.raindrop.client.look

import android.app.Activity
import androidx.compose.animation.core.tween
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontVariation
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import com.raindrop.client.R
import com.raindrop.client.core.AppModel
import uniffi.raindrop_app.Paint

/** The app's spacing steps. Anything that needs a gap takes one of these. */
object Gap {
    val xs: Dp = 4.dp
    val s: Dp = 8.dp
    val m: Dp = 12.dp
    val l: Dp = 16.dp
    val xl: Dp = 24.dp
}

/** Corner radii, by what a thing is: the larger the surface, the rounder it is, so nested corners stay concentric. */
object Corner {
    /** The conversation's sheet and dialogs. */
    val sheet = RoundedCornerShape(18.dp)

    /** Cards, menus and tiles. */
    val card = RoundedCornerShape(14.dp)

    /** Buttons, fields and rows that can be selected. */
    val control = RoundedCornerShape(10.dp)

    /** Small things inside a control. */
    val small = RoundedCornerShape(6.dp)
}

/** How long something takes that changes its shape or place. */
fun <T> settle() = tween<T>(240)

/** The theme's colours that Material has no role for. */
class Colors(paint: Paint) {
    val rail = Color(paint.rail.toInt())
    val sidebar = Color(paint.sidebar.toInt())
    val chat = Color(paint.chat.toInt())
    val raised = Color(paint.raised.toInt())
    val online = Color(paint.online.toInt())
    val lamp = Color(paint.lamp.toInt())
}

val LocalColors = staticCompositionLocalOf<Colors> { error("only inside RaindropTheme") }

/** For what is far down in a page and draws moving pictures. */
val LocalApp = staticCompositionLocalOf<AppModel> { error("only inside RaindropTheme") }

@OptIn(ExperimentalTextApi::class)
private fun cut(weight: Int, vararg axes: FontVariation.Setting) = Font(
    R.font.commissioner,
    FontWeight(weight),
    variationSettings = FontVariation.Settings(FontVariation.weight(weight), *axes),
)

private val plain = FontFamily(cut(400), cut(500), cut(700))

/**
 * The flared cut of the typeface, for the names of places: a server, a channel, a page. Everything else is in the plain
 * cut, so a flare always says "this is where you are".
 */
private val flared = FontFamily(cut(700, FontVariation.Setting("FLAR", 100f), FontVariation.Setting("VOLM", 60f)))

val TextStyle.place get() = copy(fontFamily = flared, fontWeight = FontWeight.Bold, letterSpacing = (-0.2).sp)

/** Seven sizes on a scale of about 1.18, and three weights: 400 to read, 500 for controls, 700 for names. */
private val typography = run {
    fun style(size: Double, height: Double, weight: Int) = TextStyle(
        fontFamily = plain,
        fontSize = size.sp,
        lineHeight = (size * height).sp,
        fontWeight = FontWeight(weight),
        letterSpacing = 0.sp,
    )
    Typography(
        displayLarge = style(48.0, 1.1, 700),
        displayMedium = style(40.0, 1.1, 700),
        displaySmall = style(34.0, 1.15, 700),
        headlineLarge = style(30.0, 1.2, 700),
        headlineMedium = style(27.0, 1.2, 700),
        headlineSmall = style(23.0, 1.25, 700),
        titleLarge = style(19.0, 1.3, 700),
        titleMedium = style(16.0, 1.35, 700),
        titleSmall = style(14.0, 1.4, 700),
        bodyLarge = style(15.0, 1.45, 400),
        bodyMedium = style(14.0, 1.45, 400),
        bodySmall = style(12.5, 1.4, 400),
        labelLarge = style(14.0, 1.3, 500),
        labelMedium = style(12.5, 1.35, 500),
        labelSmall = style(11.5, 1.35, 500),
    )
}

private val shapes = Shapes(
    extraSmall = Corner.small,
    small = Corner.control,
    medium = Corner.card,
    large = Corner.sheet,
    extraLarge = Corner.sheet,
)

/** Material's roles, from the theme's own colours rather than from greys Material would make up. */
private fun Paint.scheme() = (if (dark) darkColorScheme() else lightColorScheme()).copy(
    primary = Color(accent.toInt()),
    onPrimary = Color(onAccent.toInt()),
    primaryContainer = Color(tint.toInt()),
    onPrimaryContainer = Color(onTint.toInt()),
    secondary = Color(muted.toInt()),
    secondaryContainer = Color(tint.toInt()),
    onSecondaryContainer = Color(onTint.toInt()),
    tertiary = Color(attention.toInt()),
    onTertiary = Color(onAttention.toInt()),
    tertiaryContainer = Color(attentionTint.toInt()),
    onTertiaryContainer = Color(ink.toInt()),
    error = Color(error.toInt()),
    onError = Color(onError.toInt()),
    errorContainer = Color(errorTint.toInt()),
    onErrorContainer = Color(ink.toInt()),
    background = Color(sidebar.toInt()),
    onBackground = Color(ink.toInt()),
    surface = Color(chat.toInt()),
    onSurface = Color(ink.toInt()),
    onSurfaceVariant = Color(muted.toInt()),
    surfaceTint = Color.Transparent,
    surfaceContainerLowest = Color(sidebar.toInt()),
    surfaceContainerLow = Color(chat.toInt()),
    surfaceContainer = Color(between.toInt()),
    surfaceContainerHigh = Color(raised.toInt()),
    surfaceContainerHighest = Color(field.toInt()),
    outline = Color(outline.toInt()),
    outlineVariant = Color(hairline.toInt()),
    inverseSurface = Color(ink.toInt()),
    inverseOnSurface = Color(onInk.toInt()),
    inversePrimary = Color(accentOnInk.toInt()),
)

/** Has the system draw its bars so that they can be read over a dialog that reaches under them. */
@Composable
fun BarsOverDialog(isLight: Boolean = MaterialTheme.colorScheme.surface.luminance() > 0.5f) {
    val view = LocalView.current
    SideEffect {
        val window = (view.parent as? DialogWindowProvider)?.window ?: return@SideEffect
        WindowCompat.getInsetsController(window, view).run {
            isAppearanceLightStatusBars = isLight
            isAppearanceLightNavigationBars = isLight
        }
    }
}

/** Draws [content] in the theme that the person has chosen. */
@Composable
fun RaindropTheme(app: AppModel, content: @Composable () -> Unit) {
    val isSystemDark = isSystemInDarkTheme()
    LaunchedEffect(isSystemDark) { app.client.setSystemDark(isSystemDark) }
    val paint = app.paint
    val view = LocalView.current
    SideEffect {
        val window = (view.context as Activity).window
        WindowCompat.getInsetsController(window, view).run {
            isAppearanceLightStatusBars = !paint.dark
            isAppearanceLightNavigationBars = !paint.dark
        }
    }
    val scheme = remember(paint) { paint.scheme() }
    CompositionLocalProvider(
        LocalColors provides remember(paint) { Colors(paint) },
        LocalPictures provides app::picture,
        LocalApp provides app,
    ) {
        MaterialTheme(scheme, shapes, typography, content)
    }
}
