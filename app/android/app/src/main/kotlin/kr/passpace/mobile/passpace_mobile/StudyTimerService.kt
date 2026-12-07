package kr.passpace.mobile.passpace_mobile

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.SystemClock
import android.app.KeyguardManager
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.PowerManager
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.LinearLayout
import android.widget.TextView

class StudyTimerService : Service() {
    companion object {
        const val CHANNEL = "study-timer-running-v1"
        const val ID = 17041
        // [12-03] 배정 시간 도달 알림 (소리·진동이 나는 별도 채널)
        const val GOAL_CHANNEL = "study-timer-goal-v1"
        const val GOAL_ID = 17043
        private val goalNotified = mutableSetOf<String>()
        private var appVisible = true
        /** [12-03] 앱 화면이 보이는지 (MainActivity 가 알린다). 측정 중에 화면을 벗어나면 집중 잠금 화면을 띄운다. */
        fun setAppVisible(visible: Boolean) {
            appVisible = visible
            current?.updateLock()
        }
        private const val PAUSE = "kr.passpace.mobile.study-timer.PAUSE"
        private const val RESUME = "kr.passpace.mobile.study-timer.RESUME"
        // [12-05] 배정 시간 도달 예약 알람이 서비스를 깨울 때 쓰는 동작
        private const val GOAL = "kr.passpace.mobile.study-timer.GOAL"
        // [12-06] 목표 10분 전에 기기를 깨워 그때부터만 깨움 잠금을 잡는다 (몇 시간씩 잡지 않도록).
        private const val GOAL_PREPARE = "kr.passpace.mobile.study-timer.GOAL_PREPARE"
        private const val GOAL_PREPARE_ID = 17045
        private const val GOAL_WAKE_WINDOW_MS = 10 * 60 * 1000L
        var actionHandler: ((String, Boolean) -> Unit)? = null
        private var current: StudyTimerService? = null
        private val retired = mutableSetOf<String>()
        private var lastOwner: String? = null
        private var lastElapsed = 0L
        fun stopOwner(owner: String) {
            retired.add(owner)
            if (current?.owner == owner) current?.stopNow()
        }
        /** [12-05] 기록을 저장했거나 측정을 초기화했으면 "배정 시간 도달" 알림을 지운다. */
        fun dismissGoal(context: Context) {
            try {
                context.getSystemService(NotificationManager::class.java).cancel(GOAL_ID)
            } catch (_: Exception) {
                // 알림을 지우지 못해도 측정에는 영향이 없다.
            }
        }
        fun attachClient() { current?.let { stopOwner(it.owner) } }
        fun elapsed(owner: String): Long? =
            current?.takeIf { it.owner == owner }?.elapsedMillis()
                ?: if (lastOwner == owner) lastElapsed else null
    }
    private var owner = ""
    private var initial = 0L
    private var startedElapsed = 0L
    private var startedWall = 0L
    private var endWall = 0L
    private var running = false
    private var lock = false
    private var subject = ""
    private var goalMs = -1L
    private var goalMinutes = 0
    private var lockView: View? = null
    private var actionVersion = 0
    private val handler = Handler(Looper.getMainLooper())
    private val deadline = Runnable { stopNow() }
    private val goalReached = Runnable { notifyGoal() }
    private val goalPrepare = Runnable { armGoal() }
    // [12-05] 화면을 꺼도 배정 시간 도달 알림이 제때 오도록, 목표 시각까지만 기기를 깨워 둔다.
    private var goalWake: PowerManager.WakeLock? = null
    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (System.currentTimeMillis() >= endWall) stopNow() else updateLock()
        }
    }
    override fun onCreate() {
        super.onCreate()
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(CHANNEL, "진행 중인 학습", NotificationManager.IMPORTANCE_LOW)
            channel.description = "측정 중인 공부시간을 표시합니다."
            channel.setSound(null, null)
            channel.enableVibration(false)
            manager.createNotificationChannel(channel)
            val goal = NotificationChannel(GOAL_CHANNEL, "배정 시간 도달", NotificationManager.IMPORTANCE_HIGH)
            goal.description = "과목에 배정한 공부시간을 채우면 알려 줍니다."
            manager.createNotificationChannel(goal)
        }
        val filter = IntentFilter(Intent.ACTION_SCREEN_ON).apply {
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(screen, filter, Context.RECEIVER_NOT_EXPORTED)
        else registerReceiver(screen, filter)
    }
    private fun elapsedMillis(): Long = if (!running) initial else
        (initial + (SystemClock.elapsedRealtime() - startedElapsed)
            .coerceIn(0L, (endWall - startedWall).coerceAtLeast(0L))).coerceIn(0L, 86400000L)

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nextOwner = intent?.getStringExtra("owner")
        val action = intent?.action
        if (action == GOAL) {
            // 예약 알람이 깨웠다. 지금 측정 중인 타이머의 목표 시간이 실제로 됐을 때만 알린다.
            if (current !== this) stopSelf(startId)
            else if (nextOwner == owner && goalMs > 0 && elapsedMillis() >= goalMs - 1000L) notifyGoal()
            return START_NOT_STICKY
        }
        if (action == GOAL_PREPARE) {
            // 목표가 가까워졌다: 남은 시간 동안만 기기를 깨워 둔다.
            if (current !== this) stopSelf(startId)
            else if (nextOwner == owner && running && goalMs > 0 && owner !in goalNotified) armGoal()
            return START_NOT_STICKY
        }
        if (action == PAUSE || action == RESUME) {
            if (current !== this) {
                stopSelf(startId)
            } else if (nextOwner == owner && actionVersion == intent?.getIntExtra("version", -1) &&
                System.currentTimeMillis() < endWall && running == (action == PAUSE)) {
                actionHandler?.invoke(owner, action == RESUME)
            }
            return START_NOT_STICKY
        }
        val elapsed = intent?.getLongExtra("elapsedMs", -1L) ?: -1L
        val end = intent?.getLongExtra("endUtcMs", -1L) ?: -1L
        val wall = System.currentTimeMillis()
        if (nextOwner.isNullOrBlank() || nextOwner.length > 128 || nextOwner in retired ||
            elapsed !in 0L..86400000L || end <= wall || end - wall > 86400000L) {
            if (current == null) stopSelf(startId)
            return START_NOT_STICKY
        }
        owner = nextOwner; initial = elapsed; startedElapsed = SystemClock.elapsedRealtime()
        startedWall = wall; endWall = end; current = this
        running = intent?.getBooleanExtra("running", true) ?: true
        lock = intent?.getBooleanExtra("lock", false) ?: false
        subject = intent?.getStringExtra("subject")?.take(120) ?: "과목 연결 없음"
        goalMs = intent?.getLongExtra("goalMs", -1L) ?: -1L
        goalMinutes = intent?.getIntExtra("goalMinutes", 0) ?: 0
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("open_study_timer", true)
        val pending = PendingIntent.getActivity(this, ID, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        actionVersion++
        val control = Intent(this, StudyTimerService::class.java)
            .setAction(if (running) PAUSE else RESUME)
            .setData(Uri.Builder().scheme("passpace-timer").authority("control").appendPath(owner).build())
            .putExtra("owner", owner)
            .putExtra("version", actionVersion)
        val controlPending = PendingIntent.getService(this, ID, control,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        builder.setSmallIcon(R.drawable.ic_study_timer)
            .setContentTitle(if (running) "집중 타이머 · 측정 중" else "집중 타이머 · 일시정지")
            .setContentText(intent?.getStringExtra("subject")?.take(120) ?: "과목 연결 없음")
            .setContentIntent(pending).setOngoing(true).setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_SERVICE).setVisibility(Notification.VISIBILITY_PRIVATE)
            .setWhen(wall - elapsed).setShowWhen(running).setUsesChronometer(running)
            .addAction(Notification.Action.Builder(
                android.graphics.drawable.Icon.createWithResource(this,
                    if (running) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play),
                if (running) "일시정지" else "재개", controlPending).build())
        if (!running) {
            val seconds = elapsed / 1000L
            builder.setSubText(String.format(java.util.Locale.ROOT, "%02d:%02d:%02d",
                seconds / 3600L, seconds / 60L % 60L, seconds % 60L))
        }
        if (Build.VERSION.SDK_INT >= 26) builder.setTimeoutAfter(end - wall)
        if (Build.VERSION.SDK_INT >= 31) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        if (Build.VERSION.SDK_INT >= 34) startForeground(ID, builder.build(), ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        else startForeground(ID, builder.build())
        handler.removeCallbacks(deadline)
        handler.postDelayed(deadline, end - wall)
        // [12-03] 배정 시간을 채우는 순간에 한 번 알린다 (측정 중일 때만, 이미 넘겼으면 알리지 않음).
        // [12-05] 화면을 끄면 기기가 잠들어 이 예약이 늦어질 수 있다. 그래서 목표 직전부터 기기를 깨워 두고,
        //         그래도 놓칠 때를 대비해 기기를 깨우는 알람도 같이 건다 (먼저 온 쪽이 한 번만 알린다).
        cancelGoalSchedule()
        if (running && goalMs > elapsed && owner !in goalNotified) armGoal()
        updateLock()
        return START_NOT_STICKY
    }

    /**
     * [12-06] 목표까지 남은 시간이 10분 이하면 지금부터 목표까지 깨움 잠금 + 예약,
     * 더 남았으면 10분 전에 다시 부르도록 예약(기기를 깨우는 알람도 함께)만 한다.
     * 목표 시각의 기기를 깨우는 알람은 어느 쪽이든 걸어 둔다.
     */
    private fun armGoal() {
        val left = goalMs - elapsedMillis()
        if (!running || left <= 0L || owner in goalNotified) return
        val alarms = try { getSystemService(AlarmManager::class.java) } catch (_: Exception) { null }
        handler.removeCallbacks(goalReached)
        handler.removeCallbacks(goalPrepare)
        if (left <= GOAL_WAKE_WINDOW_MS) {
            handler.postDelayed(goalReached, left)
            try {
                if (goalWake?.isHeld != true) {
                    goalWake = getSystemService(PowerManager::class.java)
                        .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "passpace:study-goal").apply {
                            setReferenceCounted(false)
                        }
                }
                goalWake?.acquire(left + 10000L)
            } catch (_: Exception) {
                goalWake = null
            }
        } else {
            val until = left - GOAL_WAKE_WINDOW_MS
            handler.postDelayed(goalPrepare, until)
            try {
                alarms?.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,
                    SystemClock.elapsedRealtime() + until, goalPrepareAlarm())
            } catch (_: Exception) {
                // 알람을 걸지 못해도 위의 예약으로 깨움 잠금을 잡는다.
            }
        }
        try {
            alarms?.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + left, goalAlarm())
        } catch (_: Exception) {
            // 알람을 걸지 못해도 위의 예약으로 알린다.
        }
    }
    private fun goalPrepareAlarm(): PendingIntent = PendingIntent.getService(this, GOAL_PREPARE_ID,
        Intent(this, StudyTimerService::class.java).setAction(GOAL_PREPARE).putExtra("owner", owner),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    private fun goalAlarm(): PendingIntent = PendingIntent.getService(this, GOAL_ID,
        Intent(this, StudyTimerService::class.java).setAction(GOAL).putExtra("owner", owner),
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    private fun cancelGoalSchedule() {
        handler.removeCallbacks(goalReached)
        handler.removeCallbacks(goalPrepare)
        try {
            getSystemService(AlarmManager::class.java).cancel(goalAlarm())
            getSystemService(AlarmManager::class.java).cancel(goalPrepareAlarm())
        } catch (_: Exception) {
            // 걸어 둔 알람이 없으면 그대로 둔다.
        }
        try {
            goalWake?.let { if (it.isHeld) it.release() }
        } catch (_: Exception) {
            // 이미 풀린 잠금이다.
        }
        goalWake = null
    }
    private fun notifyGoal() {
        if (current !== this || !running || owner in goalNotified) return
        goalNotified.add(owner)
        cancelGoalSchedule()
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            .putExtra("open_study_timer", true)
        val pending = PendingIntent.getActivity(this, GOAL_ID, open,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, GOAL_CHANNEL) else Notification.Builder(this)
        builder.setSmallIcon(R.drawable.ic_study_timer)
            .setContentTitle("배정 시간 도달")
            .setContentText(if (goalMinutes > 0) "$subject · 배정 ${goalMinutes}분을 채웠어요. 기록을 저장해 주세요."
                else "$subject · 배정한 시간을 채웠어요. 기록을 저장해 주세요.")
            .setContentIntent(pending).setAutoCancel(true)
            .setCategory(Notification.CATEGORY_ALARM).setVisibility(Notification.VISIBILITY_PUBLIC)
            .setWhen(System.currentTimeMillis()).setShowWhen(true)
        if (Build.VERSION.SDK_INT < 26) {
            @Suppress("DEPRECATION")
            builder.setPriority(Notification.PRIORITY_HIGH).setDefaults(Notification.DEFAULT_ALL)
        }
        try {
            getSystemService(NotificationManager::class.java).notify(GOAL_ID, builder.build())
        } catch (_: Exception) {
            // 알림 권한이 없으면 표시하지 않는다 (측정은 계속된다).
        }
    }

    /**
     * [12-03] 집중 잠금: 측정 중에 앱 화면을 벗어나면(홈 버튼, 다른 알림을 눌러 다른 앱으로 이동 등)
     * 화면 전체를 덮는 안내를 띄우고, 버튼으로 측정 화면에 돌아오게 한다.
     * 알림창은 이 안내 위에 열리므로 내려서 볼 수는 있다. 일시정지하면 잠금이 풀린다.
     * "다른 앱 위에 표시" 권한이 없으면 아무것도 띄우지 않는다.
     */
    private fun updateLock() {
        val power = getSystemService(PowerManager::class.java)
        val keyguard = getSystemService(KeyguardManager::class.java)
        val show = current === this && running && lock && !appVisible &&
            Build.VERSION.SDK_INT >= 26 && Settings.canDrawOverlays(this) &&
            power.isInteractive && !keyguard.isKeyguardLocked
        if (show == (lockView != null)) return
        val windows = getSystemService(WindowManager::class.java)
        if (!show) {
            lockView?.let { try { windows.removeView(it) } catch (_: Exception) {} }
            lockView = null
            return
        }
        val density = resources.displayMetrics.density
        fun dp(value: Int) = (value * density).toInt()
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#151923"))
            setPadding(dp(28), dp(28), dp(28), dp(28))
            isClickable = true
        }
        fun text(value: String, size: Float, color: String, bold: Boolean, top: Int) = TextView(this).apply {
            text = value
            textSize = size
            setTextColor(Color.parseColor(color))
            if (bold) setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT).apply { topMargin = dp(top) }
        }
        layout.addView(text("PASS PACE · 집중 타이머", 13f, "#A295FF", true, 0))
        layout.addView(text("측정 중에는 다른 앱을 사용할 수 없어요", 20f, "#F2F3FA", true, 10))
        layout.addView(text(subject, 15f, "#F2F3FA", false, 14))
        layout.addView(text("공부를 멈추려면 측정 화면에서 일시정지해 주세요.\n알림창은 내려서 확인할 수 있어요.", 13f, "#A6AFC2", false, 10))
        val back = text("측정 화면으로 돌아가기", 15f, "#FFFFFF", true, 28).apply {
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#5145EE"))
                cornerRadius = dp(12).toFloat()
            }
            setPadding(dp(16), dp(15), dp(16), dp(15))
            isClickable = true
            setOnClickListener {
                try {
                    startActivity(Intent(this@StudyTimerService, MainActivity::class.java)
                        .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP or
                            Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT)
                        .putExtra("open_study_timer", true))
                } catch (_: Exception) {
                    // 화면을 열지 못하면 안내를 그대로 둔다.
                }
            }
        }
        layout.addView(back)
        val params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.OPAQUE)
        try {
            windows.addView(layout, params)
            lockView = layout
        } catch (_: Exception) {
            lockView = null
        }
    }

    private fun finishNotification() {
        if (current === this) {
            lastOwner = owner; lastElapsed = elapsedMillis(); current = null
        }
        running = false
        updateLock()
        cancelGoalSchedule()
        handler.removeCallbacks(deadline)
        stopForeground(STOP_FOREGROUND_REMOVE)
    }
    private fun stopNow() { finishNotification(); stopSelf() }
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopNow()
        super.onTaskRemoved(rootIntent)
    }
    override fun onDestroy() {
        finishNotification()
        unregisterReceiver(screen)
        super.onDestroy()
    }
    override fun onBind(intent: Intent?): IBinder? = null
}
