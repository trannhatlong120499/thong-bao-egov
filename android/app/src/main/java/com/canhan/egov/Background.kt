package com.canhan.egov

import android.annotation.SuppressLint
import android.app.AlarmManager
import android.app.PendingIntent
import android.app.Service
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/**
 * Hai cách chạy nền. Mặc định: Android tự gọi khoảng 15 phút một lần, máy để yên lâu thì thưa hơn.
 * "Luôn chạy ngầm": giữ app sống bằng một thông báo cố định và tự hẹn giờ.
 */
object Background {
    const val MINUTES = 15
    private const val JOB = 1

    fun schedule(context: Context) {
        val jobs = context.getSystemService(JobScheduler::class.java)
        if (jobs.getPendingJob(JOB) == null) {
            jobs.schedule(JobInfo.Builder(JOB, ComponentName(context, CheckJob::class.java))
                .setPeriodic(MINUTES * 60_000L).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY).setPersisted(true).build())
        }
        if (isAlwaysOn(context)) startAlways(context)
    }

    fun isScheduled(context: Context) = context.getSystemService(JobScheduler::class.java).getPendingJob(JOB) != null

    private fun settings(context: Context) = context.getSharedPreferences("settings", Context.MODE_PRIVATE)
    fun isAlwaysOn(context: Context) = settings(context).getBoolean("keepAlive", false)

    fun setAlwaysOn(context: Context, on: Boolean) {
        settings(context).edit().putBoolean("keepAlive", on).apply()
        if (on) startAlways(context) else {
            context.stopService(Intent(context, KeepAliveService::class.java))
            context.getSystemService(AlarmManager::class.java).cancel(tick(context))
        }
    }

    private fun startAlways(context: Context) {
        // Android có thể từ chối khi app đang ở nền; lần mở app sau sẽ bật lại.
        runCatching { ContextCompat.startForegroundService(context, Intent(context, KeepAliveService::class.java)) }
        scheduleTick(context)
    }

    fun scheduleTick(context: Context) = setAlarm(context, System.currentTimeMillis() + MINUTES * 60_000L, tick(context))

    private fun tick(context: Context) = PendingIntent.getBroadcast(
        context, 0, Intent(context, AlarmReceiver::class.java).setAction(AlarmReceiver.TICK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    /** Đúng giờ kể cả khi máy đang ngủ. */
    @SuppressLint("MissingPermission")
    fun setAlarm(context: Context, at: Long, intent: PendingIntent) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
        else alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, intent)
    }

    fun ignoresBattery(context: Context) = context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName)

    /** Vừa kiểm tra xong chưa lâu thì thôi (chừa một phút vì giờ hẹn hơi xê dịch). */
    suspend fun check(label: String, limit: Long) {
        if (isDue(maxOf(lastRun, Model.lastCheck ?: 0).takeIf { it > 0 }, System.currentTimeMillis(), MINUTES - 1)) {
            // Hết phiên thì đợi đăng nhập lại.
            if (Model.data.needsLogin || Model.visible) return
            lastRun = System.currentTimeMillis()
            Model.checkInBackground(label, limit)
        }
    }

    private var lastRun = 0L
}

class CheckJob : JobService() {
    private var job: Job? = null

    override fun onStartJob(params: JobParameters): Boolean {
        job = Model.scope.launch {
            try { Background.check("Android gọi", 120_000) } finally { jobFinished(params, false) }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        job?.cancel()
        return false
    }
}

/** Chỉ để Android không dừng app; việc kiểm tra do AlarmReceiver gọi. */
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val type = if (Build.VERSION.SDK_INT >= 34) android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
        runCatching { ServiceCompat.startForeground(this, 1, Notifier.running(this), type) }.onFailure { stopSelf() }
        return START_STICKY
    }
}

class AlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            TICK -> {
                if (!Background.isAlwaysOn(context)) return
                Background.scheduleTick(context)
                val awake = context.getSystemService(PowerManager::class.java).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "egov:check")
                awake.acquire(130_000)
                Model.scope.launch {
                    try { Background.check("Luôn chạy ngầm", 120_000) } finally { if (awake.isHeld) awake.release() }
                }
            }
            MEETING -> Notifier.meeting(context, intent.getStringExtra("title").orEmpty(), intent.getStringExtra("body").orEmpty())
        }
    }

    companion object {
        const val TICK = "tick"
        const val MEETING = "meeting"
    }
}

/** Khởi động lại máy hoặc vừa cập nhật app thì Android xoá giờ hẹn, nên phải đặt lại. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // Chưa mở app lần nào thì chưa có gì để hẹn.
        val meetings = Model.data.lists[Kind.meeting] ?: return
        Reminders.sync(context, meetings.items, emptyList())
        Background.schedule(context)
    }
}

object Reminders {
    private fun intent(context: Context, id: String, item: Item?): PendingIntent {
        val intent = Intent(context, AlarmReceiver::class.java).setAction(AlarmReceiver.MEETING)
            // Địa chỉ khác nhau thì Android mới coi là các lời nhắc khác nhau.
            .setData(Uri.fromParts("meet", id, null))
        if (item != null) intent.putExtra("title", "Còn 30 phút: họp lúc ${item.start}")
            .putExtra("body", listOf(item.title, item.place).filter { it.isNotEmpty() }.joinToString("\n"))
        return PendingIntent.getBroadcast(context, 0, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /** Đặt lại lịch nhắc cho khớp lịch họp vừa đọc; họp đã huỷ hoặc đổi giờ thì xoá lời nhắc cũ. */
    fun sync(context: Context, items: List<Item>, old: List<String>): List<String> {
        val plan = Reminder.plan(items, System.currentTimeMillis())
        val ids = plan.map { it.id }
        cancel(context, old - ids.toSet())
        for (r in plan) Background.setAlarm(context, r.at, intent(context, r.id, r.item))
        return ids
    }

    fun cancel(context: Context, ids: List<String>) {
        val alarms = context.getSystemService(AlarmManager::class.java)
        for (id in ids) alarms.cancel(intent(context, id, null))
    }
}
