package com.canhan.egov

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

object Notifier {
    private const val DOCS = "docs"
    private const val MEETINGS = "meetings"
    private const val RUNNING = "running"
    private const val LOGIN_ID = 2
    private var next = 100

    fun createChannels(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannels(listOf(
            NotificationChannel(DOCS, "Văn bản mới", NotificationManager.IMPORTANCE_HIGH),
            NotificationChannel(MEETINGS, "Lịch họp", NotificationManager.IMPORTANCE_HIGH),
            NotificationChannel(RUNNING, "Đang chạy ngầm", NotificationManager.IMPORTANCE_MIN)))
    }

    fun texts(kind: Kind, fresh: List<Item>): List<Pair<String, String>> {
        if (fresh.size > 4) return listOf("${fresh.size} mục mới: ${kind.label}" to "Mở app để xem danh sách.")
        return fresh.map { x ->
            if (kind == Kind.meeting) "Lịch họp mới: ${x.start} ngày ${x.date.dayMonthYear}" to listOf(x.title, x.place).filter { it.isNotEmpty() }.joinToString("\n")
            else "${kind.label}: ${x.no.ifEmpty { "chưa có số" }}" to if (x.secret) "Văn bản có độ mật, mở eGov để xem." else x.title
        }
    }

    fun announce(context: Context, kind: Kind, fresh: List<Item>) {
        for ((title, body) in texts(kind, fresh)) {
            post(context, newId(), if (kind == Kind.meeting) MEETINGS else DOCS, title, body, open(context, kind.name))
        }
    }

    fun meeting(context: Context, title: String, body: String) = post(context, newId(), MEETINGS, title, body, open(context, Kind.meeting.name))

    fun sessionExpired(context: Context) =
        post(context, LOGIN_ID, DOCS, "Cần đăng nhập lại eGov", "Phiên đăng nhập đã hết. Bấm để mở app và đăng nhập.", open(context, "login"))

    fun clearLogin(context: Context) = NotificationManagerCompat.from(context).cancel(LOGIN_ID)

    fun clearAll(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        // Giữ lại thông báo cố định của "Luôn chạy ngầm".
        manager.activeNotifications.filter { it.id != 1 }.forEach { manager.cancel(it.id) }
    }

    fun running(context: Context): Notification = NotificationCompat.Builder(context, RUNNING)
        .setSmallIcon(R.drawable.ic_inbox).setContentTitle("eGov đang chạy ngầm")
        .setContentText("Khoảng ${Background.MINUTES} phút kiểm tra văn bản mới một lần").setOngoing(true)
        .setContentIntent(open(context, "")).build()

    /** Khởi động lại app cũng không trùng số với thông báo còn đang hiện. */
    private fun newId() = (System.currentTimeMillis() / 1000 % 10_000_000).toInt() * 100 + next++ % 100

    private fun open(context: Context, target: String): PendingIntent =
        PendingIntent.getActivity(context, target.hashCode(), Intent(context, MainActivity::class.java).putExtra("open", target)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

    @SuppressLint("MissingPermission")
    private fun post(context: Context, id: Int, channel: String, title: String, body: String, open: PendingIntent) {
        val manager = NotificationManagerCompat.from(context)
        if (!manager.areNotificationsEnabled()) return
        manager.notify(id, NotificationCompat.Builder(context, channel).setSmallIcon(R.drawable.ic_inbox)
            .setContentTitle(title).setContentText(body).setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH).setAutoCancel(true).setContentIntent(open)
            // Màn hình khoá chỉ hiện là có thông báo, tuỳ cài đặt ẩn nội dung của máy.
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE).build())
    }
}
