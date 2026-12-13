package cn.sparkon.tutti.ui.devices

import androidx.compose.runtime.Composable
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.ui.live.SurfaceInitialFocus
import cn.sparkon.tutti.ui.live.SurfacesPanelScreen

/**
 * Backward-compatible entry point for `SessionPanelKind.Devices` in `SecondaryRouteHost`.
 *
 * Delegates to the unified hi-fi `Terminals and devices` surface screen ([SurfacesPanelScreen])
 * focused on open devices.
 */
@Composable
fun DevicesPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
) {
    SurfacesPanelScreen(
        app = app,
        host = host,
        sessionRef = sessionRef,
        onBack = onBack,
        initialFocus = SurfaceInitialFocus.Device,
    )
}
