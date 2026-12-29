package com.canhan.egov

import android.annotation.SuppressLint
import android.content.Context
import android.net.Uri
import android.net.http.SslError
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import kotlinx.coroutines.delay
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import org.json.JSONTokener
import kotlin.coroutines.resume

sealed class ReadError(message: String) : Exception(message) {
    class NeedLogin : ReadError("Phiên đăng nhập đã hết")
    class Timeout(ms: Long) : ReadError("Quá ${ms / 1000} giây chưa đọc xong, giữ dữ liệu cũ")
    class Network(message: String) : ReadError("Không tải được trang: $message")
}

class PageResult(o: JSONObject) {
    val items: List<Item>? = o.optJSONArray("items")?.items()
    val page = o.optInt("page", 1)
    val hasNext = o.optBoolean("hasNext")
    val total: Int? = if (o.isNull("total")) null else o.optInt("total")
}

/** Cài đặt chung cho mọi khung web của app. */
@SuppressLint("SetJavaScriptEnabled")
fun newWebView(context: Context) = WebView(context).apply {
    settings.javaScriptEnabled = true
    settings.domStorageEnabled = true
    settings.allowFileAccess = false
    settings.allowContentAccess = false
}

/** Đang ở trang đăng nhập: tên miền khác, hoặc trang chuyển tiếp /account/login của eGov. */
fun isLoginPage(url: String?): Boolean {
    val uri = url?.let(Uri::parse) ?: return false
    val host = uri.host ?: return false
    return host != EGov.HOST || uri.path.orEmpty().startsWith(EGov.LOGIN_PATH)
}

private var script: String? = null

/** Chạy một hàm của reader.js; kết quả là chuỗi, null nếu trang không trả lời. */
suspend fun WebView.call(js: String): String? {
    val code = script ?: context.assets.open("reader.js").use { it.readBytes().decodeToString() }.also { script = it }
    return run("(() => {\nif (window.egovOld) return null;\n$code\nreturn $js;\n})()")
}

suspend fun WebView.run(js: String): String? = withTimeoutOrNull(4000) {
    suspendCancellableCoroutine { next ->
        evaluateJavascript(js) { if (next.isActive) next.resume(it) }
    }
}?.let { runCatching { JSONTokener(it).nextValue() as? String }.getOrNull() }

/** Chỗ đặt các khung web ẩn: có thật trong cửa sổ, nằm dưới giao diện chính, không nhận thao tác. */
class WebHost(context: Context) : FrameLayout(context) {
    init {
        importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        descendantFocusability = FOCUS_BLOCK_DESCENDANTS
    }

    override fun dispatchTouchEvent(event: MotionEvent) = false

    companion object {
        /** Có khi app đang mở; ở nền thì trang chạy không cần cửa sổ. */
        var current: WebHost? = null
    }
}

/**
 * Mở trang trong WebView ẩn và đọc nội dung đang hiển thị bằng reader.js.
 * Không đọc cookie/token, không mở hay xử lý văn bản.
 */
class Reader(private val context: Context) {
    /** Khung rộng như máy tính để trang hiện đủ cột. */
    private val density = context.resources.displayMetrics.density
    private val width = (1280 * density).toInt()
    private val height = (900 * density).toInt()
    private var view: WebView? = null
    private var failure: ReadError? = null
    /** Các dòng của trang vừa đọc, để biết trang sau đã thật sự hiện ra. */
    private var shown: List<Item> = emptyList()
    /** Tổng số văn bản eGov ghi ở trang vừa đọc bằng `read`. */
    var total: Int? = null; private set

    val web: WebView get() = view ?: newWebView(context).also {
        it.webViewClient = Client()
        it.isFocusable = false
        it.isFocusableInTouchMode = false
        view = it
    }

    /** Đọc một danh sách. `load` chỉ được thay khi kiểm thử. */
    suspend fun read(kind: Kind, limit: Long = 45_000, load: ((WebView) -> Unit)? = null): List<Item> {
        open(kind.url, load)
        // Bảng trống có thể chỉ là chưa tải xong, nên chờ lâu hơn (8 giây).
        val result = poll("${kind.js}(\"${kind.path}\")", limit, 500) { r -> r.items?.let { if (it.isEmpty()) 16 else 3 } }
        total = result.total
        return result.items.orEmpty()
    }

    // Xem toàn bộ, từng trang một

    suspend fun firstPage(kind: Kind, load: ((WebView) -> Unit)? = null): PageResult {
        open(kind.url, load)
        val page = poll("readPage(\"${kind.path}\")", 45_000) { r -> r.items?.let { if (it.isEmpty()) 8 else 2 } }
        // Nhiều dòng mỗi trang thì tải hết danh sách nhanh hơn hẳn.
        val count = page.items?.size ?: 0
        if (!page.hasNext || !growPage(kind)) return remember(page)
        return remember(try { afterChange(kind) { (it.items?.size ?: 0) > count } } catch (e: ReadError.Timeout) { afterChange(kind) })
    }

    /** Trả về true nếu vừa đổi số dòng mỗi trang. */
    private suspend fun growPage(kind: Kind): Boolean {
        repeat(8) {
            when (web.call("($NO_FOCUS, JSON.stringify(growPage(\"${kind.path}\")))")) {
                "\"done\"" -> return true
                "\"same\"" -> return false
                else -> delay(350)
            }
        }
        return false
    }

    private fun remember(page: PageResult) = page.also { shown = it.items.orEmpty() }

    /** eGov đợi 1,5 giây sau thao tác cuối rồi mới tải lại bảng. */
    private suspend fun afterChange(kind: Kind, ok: (PageResult) -> Boolean = { true }): PageResult {
        delay(2200)
        return poll("readPage(\"${kind.path}\")", 30_000, 500) { if (it.page == 1 && ok(it)) 3 else null }
    }

    suspend fun nextPage(kind: Kind, after: Int): PageResult {
        attach()
        failure = null
        web.call("JSON.stringify(goNextPage(\"${kind.path}\", $after))")
        // Số trang đổi trước khi dữ liệu về, nên phải chờ cả các dòng đổi.
        val before = shown
        return remember(poll("readPage(\"${kind.path}\")", 30_000, 250) {
            if (it.page == after + 1 && !it.items.isNullOrEmpty() && it.items != before) 2 else null
        })
    }

    suspend fun search(kind: Kind, term: String, field: Field = Field.all): PageResult {
        attach()
        failure = null
        val text = JSONObject.quote(term)
        val how = web.call("JSON.stringify(searchDocs(\"${kind.path}\", $text, \"${field.column(kind)}\"))")
        val result = afterChange(kind)
        val items = result.items.orEmpty()
        // Máy chủ bỏ qua ô lọc theo cột thì dùng ô tìm nhanh. Văn bản mật đã ẩn trích yếu nên không so được.
        if (how != "\"column\"" || term.isEmpty() || items.isEmpty() || items.any { it.secret || it.matches(term, field) }) return remember(result)
        web.call("JSON.stringify(searchDocs(\"${kind.path}\", $text, \"\"))")
        return remember(afterChange(kind))
    }

    private suspend fun open(url: String, load: ((WebView) -> Unit)?) {
        attach()
        failure = null
        web.stopLoading()
        // Trang cũ còn hiện cho tới khi trang mới thay thế: đánh dấu để không đọc nhầm nó.
        web.run("window.egovOld = 1; ''")
        if (load != null) load(web) else web.loadUrl(url)
    }

    /** Hỏi lại đều đặn tới khi kết quả giống nhau đủ số lần. `need` trả về null nếu chưa dùng được. */
    private suspend fun poll(call: String, limit: Long, every: Long = 1000, need: (PageResult) -> Int?): PageResult {
        val deadline = System.currentTimeMillis() + limit
        var last: String? = null
        var same = 0
        var away = 0L
        while (System.currentTimeMillis() < deadline) {
            delay(every)
            failure?.let { throw it }
            if (isLoginPage(web.url)) {
                away += every
                if (away > 10_000) throw ReadError.NeedLogin()
                last = null
                continue
            }
            away = 0
            val text = web.call("JSON.stringify($call)")
            val json = text?.let { runCatching { JSONObject(it) }.getOrNull() }
            val result = if (json?.optBoolean("ready") == true) PageResult(json) else null
            val times = result?.let(need)
            if (result == null || times == null) { last = null; continue }
            same = if (text == last) same + 1 else 1
            last = text
            if (same >= times) return result
        }
        throw ReadError.Timeout(limit)
    }

    fun unload() {
        view?.let { (it.parent as? ViewGroup)?.removeView(it); it.destroy() }
        view = null
    }

    /** App đang mở thì gắn vào cửa sổ; ở nền thì tự đặt kích thước. */
    private fun attach() {
        val host = WebHost.current
        val parent = web.parent as? ViewGroup
        if (host != null && parent !== host) {
            parent?.removeView(web)
            host.addView(web, FrameLayout.LayoutParams(width, height))
        } else if (host == null) {
            parent?.removeView(web)
            web.measure(View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY), View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY))
            web.layout(0, 0, width, height)
        }
    }

    private inner class Client : WebViewClient() {
        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (request.isForMainFrame) failure = ReadError.Network(webError(request.url, error))
        }

        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
            handler.cancel()
            // Tệp phụ của trang lỗi chứng chỉ thì không tính là hỏng cả trang.
            if (Uri.parse(error.url).host == Uri.parse(view.url ?: error.url).host || isLoginPage(error.url)) failure = ReadError.Network(sslError(error))
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            unload()
            failure = ReadError.Network("trình duyệt nhúng bị Android đóng")
            return true
        }
    }

    private companion object {
        /** Bấm ô chọn số dòng thì eGov đặt con trỏ vào ô nhập của nó; không cho, để bàn phím không tự bật. */
        const val NO_FOCUS = "HTMLElement.prototype.focus = function () {}"
    }
}

/** Chỉ ghi tên máy chủ, không ghi địa chỉ đầy đủ vì có thể chứa mã đăng nhập. */
fun webError(url: Uri, error: WebResourceError) = "${error.description}\nMáy chủ: ${url.host ?: "không rõ"}\nMã lỗi: ${error.errorCode}"

fun sslError(error: SslError) = "Chứng chỉ của ${Uri.parse(error.url).host ?: "máy chủ"} không được tin cậy (lỗi ${error.primaryError})"
