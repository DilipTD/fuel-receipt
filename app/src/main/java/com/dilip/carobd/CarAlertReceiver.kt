package com.dilip.carobd

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/** Mark-as-read / reply taps from the car display: just clears the alert notification. */
class CarAlertReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, i: Intent) {
        try { ctx.getSystemService(NotificationManager::class.java)?.cancel(i.getIntExtra("id", -1)) } catch (_: Throwable) {}
    }
}
