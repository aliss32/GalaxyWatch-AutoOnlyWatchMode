package com.woauto

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.app.AlarmManager
import android.app.KeyguardManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Path
import android.graphics.Rect
import android.os.BatteryManager
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

class WoService : AccessibilityService() {

    companion object {
        const val TAG = "WOAuto"
        const val ACT_ALARM = "com.woauto.ALARM"
        const val ACT_TEST = "com.woauto.TEST"
        const val WO_PKG = "com.samsung.android.batterysavingsettings"
        const val WO_ACTION = "com.samsung.android.watch.ACTION_WATCH_ONLY"
        const val BTN_ID = "$WO_PKG:id/btn_apply"
        const val DELAY_MS = 40L * 60 * 1000
    }

    private val h = Handler(Looper.getMainLooper())
    private var tries = 0
    private var busy = false
    private var wl: PowerManager.WakeLock? = null

    private val sysRx = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.action) {
                Intent.ACTION_SCREEN_OFF -> arm(DELAY_MS)
                Intent.ACTION_SCREEN_ON -> if (!locked()) disarm()
                Intent.ACTION_USER_PRESENT -> disarm()
            }
        }
    }

    private val appRx = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.action) {
                ACT_ALARM -> fire(false)
                ACT_TEST -> {
                    val s = i.getIntExtra("s", 0)
                    if (s > 0) arm(s * 1000L) else fire(true)
                }
            }
        }
    }

    override fun onServiceConnected() {
        val f1 = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        registerReceiver(sysRx, f1, Context.RECEIVER_NOT_EXPORTED)
        val f2 = IntentFilter().apply {
            addAction(ACT_ALARM)
            addAction(ACT_TEST)
        }
        registerReceiver(appRx, f2, Context.RECEIVER_EXPORTED)
        Log.i(TAG, "connected")
    }

    override fun onDestroy() {
        try { unregisterReceiver(sysRx); unregisterReceiver(appRx) } catch (_: Exception) {}
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    private fun locked(): Boolean = getSystemService(KeyguardManager::class.java).isDeviceLocked

    private fun charging(): Boolean {
        val b = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        return (b?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
    }

    private fun pi(flag: Int): PendingIntent? =
        PendingIntent.getBroadcast(
            this, 0, Intent(ACT_ALARM).setPackage(packageName),
            flag or PendingIntent.FLAG_IMMUTABLE
        )

    private fun arm(ms: Long) {
        if (pi(PendingIntent.FLAG_NO_CREATE) != null) return
        val am = getSystemService(AlarmManager::class.java)
        am.setAndAllowWhileIdle(
            AlarmManager.ELAPSED_REALTIME_WAKEUP,
            SystemClock.elapsedRealtime() + ms,
            pi(PendingIntent.FLAG_UPDATE_CURRENT)!!
        )
        Log.i(TAG, "armed ${ms / 1000}s")
    }

    private fun disarm() {
        pi(PendingIntent.FLAG_NO_CREATE)?.let {
            getSystemService(AlarmManager::class.java).cancel(it)
            it.cancel()
            Log.i(TAG, "disarmed")
        }
    }

    private fun fire(force: Boolean) {
        disarm()
        if (!force) {
            if (!locked()) { Log.i(TAG, "skip: not locked"); return }
            if (charging()) { Log.i(TAG, "skip: charging"); return }
        }
        if (busy) return
        busy = true
        tries = 0
        val pm = getSystemService(PowerManager::class.java)
        @Suppress("DEPRECATION")
        wl = pm.newWakeLock(
            PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
            "woauto:fire"
        ).also { it.acquire(45_000) }
        Log.i(TAG, "fire force=$force")
        h.postDelayed({ launch() }, 800)
    }

    private fun launch() {
        try {
            startActivity(
                Intent(WO_ACTION).setPackage(WO_PKG).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            Log.i(TAG, "activity started")
        } catch (e: Exception) {
            Log.e(TAG, "start failed: $e")
            done()
            return
        }
        h.postDelayed({ step() }, 1500)
    }

    private fun step() {
        if (++tries > 16) { Log.w(TAG, "gave up"); done(); return }
        val root = rootInActiveWindow
        if (root == null || root.packageName?.toString() != WO_PKG) {
            h.postDelayed({ step() }, 1000)
            return
        }
        val btn = root.findAccessibilityNodeInfosByViewId(BTN_ID).firstOrNull()
        if (btn != null && btn.isVisibleToUser) {
            click(btn)
            return
        }
        findScrollable(root)?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD)
        h.postDelayed({ step() }, 700)
    }

    private fun click(btn: AccessibilityNodeInfo) {
        var n: AccessibilityNodeInfo? = btn
        var ok = false
        while (n != null && !ok) {
            if (n.isClickable) ok = n.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            n = n.parent
        }
        if (!ok) {
            val r = Rect()
            btn.getBoundsInScreen(r)
            tap(r.centerX().toFloat(), r.centerY().toFloat())
        }
        Log.i(TAG, "click ok=$ok")
        done()
    }

    private fun findScrollable(n: AccessibilityNodeInfo): AccessibilityNodeInfo? {
        if (n.isScrollable) return n
        for (i in 0 until n.childCount) {
            val c = n.getChild(i) ?: continue
            findScrollable(c)?.let { return it }
        }
        return null
    }

    private fun tap(x: Float, y: Float) {
        val p = Path().apply { moveTo(x, y) }
        dispatchGesture(
            GestureDescription.Builder()
                .addStroke(GestureDescription.StrokeDescription(p, 0, 60)).build(),
            null, null
        )
    }

    private fun done() {
        busy = false
        try { wl?.release() } catch (_: Exception) {}
    }
}
