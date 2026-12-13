package com.woauto

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Path
import android.graphics.Rect
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.BatteryManager
import android.os.Build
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
        const val ACT_STATUS = "com.woauto.STATUS"
        const val EXTRA_FORCE = "force"
        const val WO_PKG = "com.samsung.android.batterysavingsettings"
        const val WO_ACTION = "com.samsung.android.watch.ACTION_WATCH_ONLY"
        const val BTN_ID = "$WO_PKG:id/btn_apply"

        // Switches to Watch Only mode 60 minutes after removal from wrist
        const val DELAY_MS = 60L * 60 * 1000L
        const val DEBOUNCE_MS = 5L * 1000L

        @Volatile
        var lastOffBody: Boolean? = null
    }

    private val h = Handler(Looper.getMainLooper())
    private var tries = 0
    private var busy = false
    private var forceRun = false
    private var wl: PowerManager.WakeLock? = null
    private var debounceWl: PowerManager.WakeLock? = null
    private var pendingDebounce: Runnable? = null
    private var offbodySensor: Sensor? = null

    private val sensorRx = object : SensorEventListener {
        override fun onSensorChanged(e: SensorEvent) {
            val raw = e.values.firstOrNull() ?: return
            val isOffBody = raw == 0f
            val prev = lastOffBody
            lastOffBody = isOffBody
            Log.i(TAG, "sensor offBody=$isOffBody raw=$raw prev=$prev charging=${charging()}")
            if (isOffBody) {
                if (!charging()) scheduleOffBodyArm()
            } else {
                cancelDebounce()
                disarm()
            }
        }

        override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}
    }

    private val sysRx = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.action) {
                Intent.ACTION_POWER_CONNECTED -> {
                    Log.i(TAG, "power connected -> disarm")
                    cancelDebounce()
                    disarm()
                }
                Intent.ACTION_POWER_DISCONNECTED -> {
                    Log.i(TAG, "power disconnected offBody=$lastOffBody")
                    if (lastOffBody == true) {
                        arm(DELAY_MS, replace = false, force = false)
                    }
                }
            }
        }
    }

    private val appRx = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.action) {
                ACT_ALARM -> {
                    val force = i.getBooleanExtra(EXTRA_FORCE, false)
                    fire(force)
                }
                ACT_TEST -> {
                    val s = i.getIntExtra("s", 0)
                    val force = i.getBooleanExtra(EXTRA_FORCE, false)
                    if (s > 0) {
                        cancelDebounce()
                        arm(s * 1000L, replace = true, force = force)
                    } else {
                        fire(true)
                    }
                }
                ACT_STATUS -> {
                    val am = getSystemService(AlarmManager::class.java)
                    val exact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
                    val armed = pi(PendingIntent.FLAG_NO_CREATE, false) != null
                    Log.i(
                        TAG,
                        "status offBody=$lastOffBody charging=${charging()} armed=$armed exact=$exact busy=$busy sensor=${offbodySensor?.name}"
                    )
                }
            }
        }
    }

    override fun onServiceConnected() {
        val f1 = IntentFilter().apply {
            addAction(Intent.ACTION_POWER_CONNECTED)
            addAction(Intent.ACTION_POWER_DISCONNECTED)
        }
        registerReceiver(sysRx, f1, Context.RECEIVER_NOT_EXPORTED)

        val f2 = IntentFilter().apply {
            addAction(ACT_ALARM)
            addAction(ACT_TEST)
            addAction(ACT_STATUS)
        }
        registerReceiver(appRx, f2, Context.RECEIVER_EXPORTED)

        val sm = getSystemService(SensorManager::class.java)
        offbodySensor = sm.getDefaultSensor(Sensor.TYPE_LOW_LATENCY_OFFBODY_DETECT, true)
            ?: sm.getDefaultSensor(Sensor.TYPE_LOW_LATENCY_OFFBODY_DETECT)
        val sensor = offbodySensor
        if (sensor != null) {
            val ok = sm.registerListener(sensorRx, sensor, SensorManager.SENSOR_DELAY_NORMAL)
            Log.i(TAG, "connected sensor=${sensor.name} wakeUp=${sensor.isWakeUpSensor} reg=$ok delay=${DELAY_MS / 1000}s")
        } else {
            Log.e(TAG, "connected WITHOUT offbody sensor!")
        }
    }

    override fun onDestroy() {
        cancelDebounce()
        disarm()
        try {
            getSystemService(SensorManager::class.java).unregisterListener(sensorRx)
        } catch (_: Exception) {}
        try {
            unregisterReceiver(sysRx)
            unregisterReceiver(appRx)
        } catch (_: Exception) {}
        done()
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {}
    override fun onInterrupt() {}

    private fun charging(): Boolean {
        val b = registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        return (b?.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0) ?: 0) != 0
    }

    private fun scheduleOffBodyArm() {
        if (pi(PendingIntent.FLAG_NO_CREATE, false) != null) return
        if (pendingDebounce != null) return
        val pm = getSystemService(PowerManager::class.java)
        debounceWl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "woauto:debounce")
            .also { it.acquire(DEBOUNCE_MS + 3_000L) }
        val r = Runnable {
            pendingDebounce = null
            releaseDebounceWl()
            if (lastOffBody == true && !charging()) {
                val remain = (DELAY_MS - DEBOUNCE_MS).coerceAtLeast(1_000L)
                arm(remain, replace = false, force = false)
            } else {
                Log.i(TAG, "debounce skip offBody=$lastOffBody charging=${charging()}")
            }
        }
        pendingDebounce = r
        h.postDelayed(r, DEBOUNCE_MS)
        Log.i(TAG, "offbody debounce ${DEBOUNCE_MS / 1000}s")
    }

    private fun cancelDebounce() {
        pendingDebounce?.let {
            h.removeCallbacks(it)
            pendingDebounce = null
            Log.i(TAG, "debounce canceled")
        }
        releaseDebounceWl()
    }

    private fun releaseDebounceWl() {
        try {
            if (debounceWl?.isHeld == true) debounceWl?.release()
        } catch (_: Exception) {}
        debounceWl = null
    }

    private fun pi(flag: Int, force: Boolean): PendingIntent? =
        PendingIntent.getBroadcast(
            this,
            0,
            Intent(ACT_ALARM).setPackage(packageName).putExtra(EXTRA_FORCE, force),
            flag or PendingIntent.FLAG_IMMUTABLE
        )

    private fun arm(ms: Long, replace: Boolean, force: Boolean) {
        if (replace) {
            disarm()
        } else if (pi(PendingIntent.FLAG_NO_CREATE, false) != null) {
            return
        }
        val am = getSystemService(AlarmManager::class.java)
        val triggerAt = SystemClock.elapsedRealtime() + ms
        val pending = pi(PendingIntent.FLAG_UPDATE_CURRENT, force)!!
        val canExact = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
        var usedExact = false
        if (canExact) {
            try {
                am.setExactAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pending)
                usedExact = true
            } catch (e: SecurityException) {
                Log.w(TAG, "exact alarm denied, fallback: $e")
                am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pending)
            }
        } else {
            am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pending)
        }
        Log.i(TAG, "armed ${ms / 1000}s exact=$usedExact replace=$replace force=$force")
    }

    private fun disarm() {
        pi(PendingIntent.FLAG_NO_CREATE, false)?.let {
            getSystemService(AlarmManager::class.java).cancel(it)
            it.cancel()
            Log.i(TAG, "disarmed")
        }
    }

    private fun shouldAbort(): Boolean = !forceRun && (lastOffBody != true || charging())

    private fun fire(force: Boolean) {
        disarm()
        if (!force) {
            if (lastOffBody != true) { Log.i(TAG, "skip: on-body ($lastOffBody)"); return }
            if (charging()) { Log.i(TAG, "skip: charging"); return }
        }
        if (busy) return
        busy = true
        forceRun = force
        tries = 0
        val pm = getSystemService(PowerManager::class.java)
        @Suppress("DEPRECATION")
        wl = pm.newWakeLock(
            PowerManager.SCREEN_BRIGHT_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
            "woauto:fire"
        ).also { it.acquire(45_000) }
        Log.i(TAG, "fire force=$force offBody=$lastOffBody")
        h.postDelayed({ launch() }, 800)
    }

    private fun launch() {
        if (shouldAbort()) {
            Log.i(TAG, "aborted before launch: offBody=$lastOffBody charging=${charging()}")
            done()
            return
        }
        try {
            startActivity(
                Intent(WO_ACTION)
                    .setPackage(WO_PKG)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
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
        if (shouldAbort()) {
            Log.i(TAG, "aborted during step: offBody=$lastOffBody charging=${charging()}")
            done()
            return
        }
        if (++tries > 16) { Log.w(TAG, "gave up"); done(); return }
        val root = rootInActiveWindow
        if (root == null || root.packageName?.toString() != WO_PKG) {
            h.postDelayed({ step() }, 1000)
            return
        }
        val dm = resources.displayMetrics
        val btn = root.findAccessibilityNodeInfosByViewId(BTN_ID).firstOrNull()
        if (btn != null && btn.isVisibleToUser) {
            val r = Rect()
            btn.getBoundsInScreen(r)
            if (r.width() > 20 && r.height() > 20 && r.centerY() in 10 until (dm.heightPixels - 10)) {
                click(btn, r)
                return
            }
        }
        val scrolled = findScrollable(root)?.performAction(AccessibilityNodeInfo.ACTION_SCROLL_FORWARD) == true
        if (!scrolled) {
            swipeUp(dm.widthPixels.toFloat(), dm.heightPixels.toFloat())
        }
        h.postDelayed({ step() }, 700)
    }

    private fun click(btn: AccessibilityNodeInfo, r: Rect) {
        var n: AccessibilityNodeInfo? = btn
        var ok = false
        while (n != null && !ok) {
            if (n.isClickable) ok = n.performAction(AccessibilityNodeInfo.ACTION_CLICK)
            n = n.parent
        }
        if (!ok) {
            tap(r.centerX().toFloat(), r.centerY().toFloat())
        }
        Log.i(TAG, "click ok=$ok bounds=$r")
        h.postDelayed({ done() }, 2000)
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

    private fun swipeUp(w: Float, hPx: Float) {
        val cx = w * 0.5f
        val p = Path().apply {
            moveTo(cx, hPx * 0.78f)
            lineTo(cx, hPx * 0.22f)
        }
        dispatchGesture(
            GestureDescription.Builder()
                .addStroke(GestureDescription.StrokeDescription(p, 0, 220)).build(),
            null, null
        )
    }

    private fun done() {
        busy = false
        forceRun = false
        try {
            if (wl?.isHeld == true) wl?.release()
        } catch (_: Exception) {}
        wl = null
    }
}
