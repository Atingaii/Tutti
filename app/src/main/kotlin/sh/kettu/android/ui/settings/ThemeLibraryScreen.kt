package cn.sparkon.tutti.ui.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.GenericShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemePreviewColors
import cn.sparkon.tutti.theme.ThemeStore
import cn.sparkon.tutti.theme.rememberThemeStore
import cn.sparkon.tutti.ui.marketplace.StandaloneInstalledThemesScreen

/** Diagonal lower-right clip shape shared by System preview cards and dual light/dark theme swatches. */
internal val ThemeDiagonalBottomRightShape = GenericShape { size, _ ->
    moveTo(size.width, 0f)
    lineTo(size.width, size.height)
    lineTo(0f, size.height)
    close()
}

/**
 * Miniature Home screen preview rendered using a resolved [ThemePreviewColors] palette.
 * Used for Color Mode cards and Marketplace theme detail previews.
 */
@Composable
fun ThemeMiniPhonePreview(
    preview: ThemePreviewColors,
    modifier: Modifier = Modifier,
) {
    Box(
        modifier = modifier
            .fillMaxSize()
            .background(preview.bg),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 9.dp, vertical = 10.dp),
        ) {
            // Top bar sketch: avatar + computer capsule
            Row(
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Box(modifier = Modifier.size(10.dp).clip(CircleShape).background(preview.ink.copy(alpha = 0.8f)))
                Box(modifier = Modifier.width(30.dp).height(10.dp).clip(CircleShape).background(preview.subtle))
            }
            Spacer(Modifier.height(9.dp))
            // Greeting bar
            Box(
                modifier = Modifier
                    .fillMaxWidth(0.64f)
                    .height(5.5.dp)
                    .clip(RoundedCornerShape(3.dp))
                    .background(preview.ink),
            )
            Spacer(Modifier.height(4.dp))
            // Three session rows (first marked with theme accent)
            repeat(3) { idx ->
                Spacer(Modifier.height(7.dp))
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(9.dp)
                            .clip(CircleShape)
                            .background(if (idx == 0) preview.accent else preview.subtle),
                    )
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(if (idx == 2) 0.62f else 0.92f)
                                .height(3.5.dp)
                                .clip(CircleShape)
                                .background(preview.line),
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(if (idx == 1) 0.50f else 0.72f)
                                .height(2.5.dp)
                                .clip(CircleShape)
                                .background(preview.subtle),
                        )
                    }
                }
            }
        }
        // Floating pill tab bar + circular action button
        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .padding(horizontal = 9.dp, vertical = 8.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(13.dp)
                    .clip(CircleShape)
                    .background(preview.bar)
                    .border(0.5.dp, preview.edge, CircleShape),
            )
            Box(
                modifier = Modifier
                    .size(13.dp)
                    .clip(CircleShape)
                    .background(preview.bar)
                    .border(0.5.dp, preview.edge, CircleShape),
            )
        }
    }
}

/** 40x40 diagonal split light/dark swatch tile. */
@Composable
fun ThemeDiagonalSwatch(
    light: ThemePreviewColors,
    dark: ThemePreviewColors,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    Box(
        modifier = modifier
            .size(40.dp)
            .clip(shape)
            .border(0.5.dp, colors.lineStrong, shape),
    ) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(light.bg),
        ) {
            Box(
                modifier = Modifier
                    .align(Alignment.TopStart)
                    .padding(6.dp)
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(light.accent),
            )
        }
        Box(
            modifier = Modifier
                .fillMaxSize()
                .clip(ThemeDiagonalBottomRightShape)
                .background(dark.bg),
        ) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .padding(6.dp)
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(dark.accent),
            )
        }
    }
}

/**
 * Compatibility entry for `AppRoute.ThemeLibrary`: delegates to [StandaloneInstalledThemesScreen]
 * so unpaired/offline users can switch between built-in Kettu and cached local themes, while
 * Marketplace Themes handles remote discovery, installation, and package management.
 */
@Composable
fun ThemeLibraryScreen(
    app: AppModel,
    onBack: () -> Unit,
    themeStore: ThemeStore = rememberThemeStore(),
    onNavigate: (AppRoute) -> Unit = {},
) {
    StandaloneInstalledThemesScreen(
        app = app,
        themeStore = themeStore,
        onBack = onBack,
        onNavigate = onNavigate,
    )
}
