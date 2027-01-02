package com.movelook.app

import android.app.Application
import com.movelook.platform.notifications.NotificationRouter

class MoveLookApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        NotificationRouter.ensureChannels(this)
    }
}
