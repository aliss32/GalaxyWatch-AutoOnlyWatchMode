package com.woauto

import android.app.Activity
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.widget.TextView

class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val s = Settings.Secure.getString(contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)
        val on = s?.contains(packageName) == true
        setContentView(TextView(this).apply {
            text = "WatchOnlyAuto\nServis: " + if (on) "acik" else "kapali"
            gravity = Gravity.CENTER
            textSize = 16f
            setPadding(60, 60, 60, 60)
        })
    }
}
