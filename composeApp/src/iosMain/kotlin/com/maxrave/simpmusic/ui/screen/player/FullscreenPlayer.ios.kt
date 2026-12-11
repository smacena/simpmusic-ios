package com.maxrave.simpmusic.ui.screen.player

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import kotlinx.cinterop.ExperimentalForeignApi
import kotlinx.cinterop.useContents
import platform.Foundation.NSNotificationCenter
import platform.UIKit.UIApplication
import platform.UIKit.UIScreen

/**
 * The iOS side of FullScreenRotationImmersive.android.kt: landscape while the fullscreen video is
 * up, system bars hidden, screen kept on; on leaving, back to the orientation it was opened in.
 * Orientation and the status bar belong to the SwiftUI host (iosApp/ContentView.swift), so they are
 * asked for with a notification it listens to.
 */
@OptIn(ExperimentalForeignApi::class)
@Composable
actual fun FullScreenRotationImmersive(
    onLaunch: () -> Unit,
    onDispose: () -> Unit,
) {
    val wasPortrait = remember { UIScreen.mainScreen.bounds.useContents { size.width < size.height } }
    DisposableEffect(true) {
        onLaunch.invoke()
        UIApplication.sharedApplication.idleTimerDisabled = true
        postImmersive(on = true, restorePortrait = wasPortrait)
        onDispose {
            UIApplication.sharedApplication.idleTimerDisabled = false
            postImmersive(on = false, restorePortrait = wasPortrait)
            onDispose.invoke()
        }
    }
}

private fun postImmersive(
    on: Boolean,
    restorePortrait: Boolean,
) {
    NSNotificationCenter.defaultCenter.postNotificationName(
        aName = "SimpMusicFullscreenImmersive",
        `object` = null,
        userInfo = mapOf<Any?, Any?>("on" to on, "restorePortrait" to restorePortrait),
    )
}
