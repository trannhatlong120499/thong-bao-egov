package com.canhan.egov

import android.annotation.SuppressLint
import android.app.Application
import android.content.Context
import android.webkit.CookieManager
import android.webkit.WebStorage
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

class EgovApp : Application() {
    override fun onCreate() {
        super.onCreate()
        Model.start(this)
    }
}

/** Điều phối kiểm tra, lưu, đăng nhập, xoá. Mọi thứ ở đây chạy trên luồng giao diện. */
@SuppressLint("StaticFieldLeak")
object Model {
    /** Lịch họp đọc trước để lời nhắc luôn mới nhất. */
    val fullOrder = listOf(Kind.meeting, Kind.docIn, Kind.docOut)

    lateinit var app: Context; private set
    lateinit var store: Store; private set
    lateinit var reader: Reader; private set
    lateinit var lists: Map<Kind, FullList>; private set
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    var data by mutableStateOf(AppData()); private set
    /** Danh sách đang đọc ở lượt kiểm tra đầy đủ; null là không có lượt nào. */
    var checking by mutableStateOf<Kind?>(null)
    var errors by mutableStateOf<Map<Kind, String>>(emptyMap()); private set
    var storageError by mutableStateOf<String?>(null); private set
    /** Lần kiểm tra xong gần nhất từ khi mở app; danh sách đầy đủ đợi mốc này mới tải. */
    var lastCheck by mutableStateOf<Long?>(null); private set
    var tab by mutableStateOf(Kind.docIn)
    var showLogin by mutableStateOf(false)
    var askLogin by mutableStateOf(false)
    /** Giao diện đang hiện trên màn hình. */
    var visible = false
    var demo = false

    private class Running(val job: Job, val full: Boolean)
    private var running: Running? = null

    fun start(context: Context) {
        app = context
        store = Store(context)
        reader = Reader(context)
        lists = listOf(Kind.docIn, Kind.docOut).associateWith { FullList(it, store, Reader(context)) }
        data = store.loadData()
        Files.clear(context)
        Notifier.createChannels(context)
    }

    private fun update(new: AppData) {
        data = new
        if (demo) return
        val generation = store.generation
        scope.launch {
            storageError = runCatching { store.saveData(generation) { data } }.exceptionOrNull()?.let { "Không lưu được dữ liệu: ${it.message}" }
        }
    }

    // Kiểm tra khi app đang mở

    suspend fun appOpened() {
        if (demo) return
        Background.schedule(app)
        // Quay lại app trong vòng 10 phút thì dùng tiếp; lần trước bị lỗi hoặc hết phiên thì vẫn kiểm tra lại ngay.
        if (isDue(lastCheck, System.currentTimeMillis(), 10) || data.needsLogin || errors.isNotEmpty()) checkAll()
    }

    suspend fun checkAll() {
        if (demo) return
        while (true) {
            val now = running ?: break
            // Lượt nền còn dở thì dừng, để người dùng khỏi phải đợi nó.
            if (!now.full) now.job.cancel()
            now.job.join()
            if (running === now) running = null
            if (now.full) return
        }
        // Đang đăng nhập thì không chen ngang.
        if (showLogin) return
        launch(true) { checkEverything() }.join()
    }

    private fun launch(full: Boolean, work: suspend () -> Unit): Job {
        val job = scope.launch(start = kotlinx.coroutines.CoroutineStart.LAZY) { work() }
        val mine = Running(job, full)
        running = mine
        job.invokeOnCompletion { scope.launch { if (running === mine) running = null } }
        job.start()
        return job
    }

    private suspend fun checkEverything() {
        try {
            for (kind in fullOrder) {
                checking = kind
                try {
                    keep(kind, reader.read(kind))
                } catch (e: CancellationException) {
                    throw e
                } catch (e: ReadError.NeedLogin) {
                    return sessionExpired()
                } catch (e: Exception) {
                    errors = errors + (kind to (e.message ?: "Lỗi không rõ"))
                }
            }
            lastCheck = System.currentTimeMillis()
        } finally {
            checking = null
        }
    }

    // Kiểm tra ở nền

    /** Đọc lần lượt các danh sách cho tới khi hết `limit` mili giây. `label` là tên ghi trong nhật ký. */
    suspend fun checkInBackground(label: String, limit: Long) {
        if (demo || showLogin || visible || running != null) return
        val begin = System.currentTimeMillis()
        val parts = ArrayList<String>()
        fun log(end: Long?) {
            val run = Run(begin, end, (listOf(label) + parts).joinToString(" · "))
            update(data.copy(runs = (listOf(run) + data.runs.filter { it.start != begin }).take(100)))
        }
        val order = backgroundOrder(data.turn, data.lists[Kind.meeting]?.updatedAt, begin)
        update(data.copy(turn = (data.turn + 1) % 2))
        log(null)
        val job = launch(false) {
            var done = 0
            try {
                for (kind in order) {
                    val left = begin + limit - System.currentTimeMillis()
                    if (left < 6000) { parts += "${kind.label}: để lượt sau"; continue }
                    try {
                        val fresh = keep(kind, reader.read(kind, minOf(45_000, left)))
                        parts += "${kind.label}: $fresh mới"
                        done++
                    } catch (e: ReadError.NeedLogin) {
                        sessionExpired()
                        parts += "Hết phiên, cần đăng nhập lại"
                        break
                    } catch (e: CancellationException) {
                        parts += "${kind.label}: bị dừng"
                        throw e
                    } catch (e: Exception) {
                        parts += "${kind.label}: ${e.message}"
                    }
                }
                // Đọc đủ cả ba danh sách thì mở app trong 10 phút tới khỏi cập nhật lại.
                if (done == order.size) lastCheck = System.currentTimeMillis()
            } finally {
                log(System.currentTimeMillis())
            }
        }
        try { job.join() } finally { job.cancel() }
    }

    // Kết quả

    private fun keep(kind: Kind, items: List<Item>): Int {
        val (snapshot, fresh) = Snapshot.merge(data.lists[kind], items, kind, System.currentTimeMillis(), reader.total)
        var next = data.copy(lists = data.lists + (kind to snapshot), needsLogin = false)
        errors = errors - kind
        Notifier.clearLogin(app)
        Notifier.announce(app, kind, fresh)
        if (kind == Kind.meeting) next = next.copy(reminders = Reminders.sync(app, items, data.reminders))
        update(next)
        return fresh.size
    }

    /** Chỉ báo một lần cho tới khi đọc lại được. */
    private fun sessionExpired() {
        if (data.needsLogin) return
        update(data.copy(needsLogin = true))
        if (visible) askLogin = true else Notifier.sessionExpired(app)
    }

    // Đăng nhập và xoá dữ liệu

    fun openLogin() {
        running?.job?.cancel()
        askLogin = false
        showLogin = true
    }

    fun loginDone() {
        showLogin = false
        CookieManager.getInstance().flush()
        scope.launch { checkAll() }
    }

    suspend fun clear(session: Boolean) {
        running?.job?.let { it.cancel(); it.join() }
        reader.unload()
        lists.values.forEach { it.reset() }
        Files.clear(app)
        Notifier.clearAll(app)
        Reminders.cancel(app, data.reminders)
        store.deleteAll()
        errors = emptyMap()
        lastCheck = null
        if (session) {
            CookieManager.getInstance().removeAllCookies(null)
            WebStorage.getInstance().deleteAllData()
            newWebView(app).apply { clearCache(true); destroy() }
        }
        update(AppData(needsLogin = session))
    }

    fun showDemo(sample: AppData) {
        demo = true
        data = sample
    }
}
