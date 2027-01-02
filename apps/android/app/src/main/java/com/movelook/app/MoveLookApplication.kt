package com.movelook.app

import android.app.Application
import com.movelook.core.session.SessionCoordinator
import com.movelook.platform.notifications.NotificationRouter

class MoveLookApplication : Application() {
    val sessionCoordinator: SessionCoordinator by lazy {
        SessionCoordinator(applicationContext)
    }

    override fun onCreate() {
        super.onCreate()
        NotificationRouter.ensureChannels(this)
    }
}
