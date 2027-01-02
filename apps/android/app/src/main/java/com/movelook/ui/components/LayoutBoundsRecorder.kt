package com.movelook.ui.components

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import kotlin.math.roundToInt

data class LogicalRect(
    val x: Float,
    val y: Float,
    val width: Float,
    val height: Float,
) {
    fun toList(): List<Float> = listOf(
        round2(x),
        round2(y),
        round2(width),
        round2(height),
    )

    companion object {
        private fun round2(v: Float): Float = (v * 100f).roundToInt() / 100f
    }
}

class LayoutBoundsRegistry {
    var rootOriginPx: Offset = Offset.Zero
    var viewportWidthDp: Float = 0f
    var viewportHeightDp: Float = 0f
    private val entries = LinkedHashMap<String, LogicalRect>()

    fun clear() {
        entries.clear()
    }

    fun removeElement(key: String) {
        entries.remove(key)
    }

    fun recordRoot(coords: LayoutCoordinates, density: Float) {
        rootOriginPx = coords.positionInRoot()
        viewportWidthDp = coords.size.width / density
        viewportHeightDp = coords.size.height / density
    }

    fun recordElement(key: String, coords: LayoutCoordinates, density: Float) {
        val pos = coords.positionInRoot() - rootOriginPx
        val wDp = coords.size.width / density
        val hDp = coords.size.height / density
        val xDp = pos.x / density
        val yDp = pos.y / density
        if (wDp <= 0f || hDp <= 0f) return
        entries[key] = LogicalRect(xDp, yDp, wDp, hDp)
    }

    fun visibleElements(): Map<String, LogicalRect> {
        val vh = viewportHeightDp
        if (vh <= 0f) return entries.toMap()
        return entries.filterValues { r ->
            r.width > 0f && r.height > 0f && r.y < vh && (r.y + r.height) > 0f
        }
    }
}

val LocalLayoutBoundsRegistry = staticCompositionLocalOf<LayoutBoundsRegistry?> { null }

@Composable
fun Modifier.v31PageRoot(): Modifier {
    val registry = LocalLayoutBoundsRegistry.current
    val density = LocalDensity.current.density
    return this.testTag("page-root").then(
        if (registry != null) {
            Modifier.onGloballyPositioned { coords ->
                registry.recordRoot(coords, density)
            }
        } else {
            Modifier
        }
    )
}

@Composable
fun Modifier.v31Measured(key: String): Modifier {
    val registry = LocalLayoutBoundsRegistry.current
    val density = LocalDensity.current.density
    if (registry != null) {
        DisposableEffect(registry, key) {
            onDispose {
                registry.removeElement(key)
            }
        }
    }
    return this.testTag(key).then(
        if (registry != null) {
            Modifier.onGloballyPositioned { coords ->
                registry.recordElement(key, coords, density)
            }
        } else {
            Modifier
        }
    )
}
