package com.woauto

import android.app.Activity
import android.app.AlarmManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.widget.TextView

class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val s = Settings.Secure.getString(contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)
        val on = s?.contains(packageName) == true
        val am = getSystemService(AlarmManager::class.java)
        val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
        val bodyStr = when (WoService.lastOffBody) {
            true -> "cikarildi"
            false -> "bilekte"
            null -> "bekleniyor"
        }
        val delaySec = WoService.DELAY_MS / 1000
        val delayStr = if (delaySec >= 60 && delaySec % 60 == 0L) "${delaySec / 60} dk" else "$delaySec sn"
        setContentView(TextView(this).apply {
            text = "WatchOnlyAuto\n" +
                "Servis: ${if (on) "acik" else "kapali"}\n" +
                "Bilek: $bodyStr\n" +
                "Tam alarm: ${if (exact) "evet" else "hayir"}\n" +
                "Sure: $delayStr"
            gravity = Gravity.CENTER
            textSize = 14f
            setPadding(40, 40, 40, 40)
        })
    }
}
