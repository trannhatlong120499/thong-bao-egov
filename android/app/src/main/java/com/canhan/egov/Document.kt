package com.canhan.egov

import android.content.Context
import android.net.Uri
import android.net.http.SslError
import android.util.Base64
import android.webkit.RenderProcessGoneDetail
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Toast
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL

data class DocFile(val name: String, val type: String)

data class Detail(val fields: List<Pair<String, String>>, val files: List<DocFile>) {
    companion object {
        fun of(o: JSONObject): Detail {
            val fields = o.getJSONArray("fields")
            val files = o.getJSONArray("files")
            return Detail(List(fields.length()) { fields.getJSONObject(it).run { getString("name") to getString("value") } },
                List(files.length()) { files.getJSONObject(it).run { DocFile(getString("name"), getString("type")) } })
        }
    }
}

sealed interface FileState {
    data object Loading : FileState
    data class Ready(val file: File) : FileState
    data class Failed(val message: String) : FileState
}

/** Đọc trang chi tiết bằng một WebView nằm dưới, rồi tải tạm tệp người dùng chọn. */
class DocumentModel(private val context: Context, private val url: String, private val html: String? = null) {
    var detail by mutableStateOf<Detail?>(null); private set
    var error by mutableStateOf<String?>(null); private set
    var needsLogin by mutableStateOf(false); private set
    var selected by mutableIntStateOf(0)
    val files = mutableStateMapOf<Int, FileState>()
    val currentFile get() = (files[selected] as? FileState.Ready)?.file

    /** Đang đợi trang chuyển tới địa chỉ tệp sau khi bấm nút tải. */
    private var captured: CompletableDeferred<String>? = null
    private val oneAtATime = Mutex()
    private var loading = false

    val web: WebView = newWebView(context).apply {
        webViewClient = Client()
        webChromeClient = WebChromeClient()
        settings.builtInZoomControls = true
        settings.displayZoomControls = false
        setDownloadListener { address, _, _, _, _ -> if (captured?.complete(address) != true) openFromPage(address) }
    }

    fun start() {
        error = null
        if (html != null) web.loadDataWithBaseURL("https://example.invalid/", html, "text/html", "utf-8", null) else web.loadUrl(url)
    }

    suspend fun load() {
        if (detail != null || loading) return
        loading = true
        try { readDetail() } finally { loading = false }
    }

    private suspend fun readDetail() {
        error = null
        needsLogin = false
        var last: String? = null
        var away = 0
        repeat(60) {
            delay(700)
            if (error != null) return
            if (html == null && isLoginPage(web.url)) {
                away += 700
                if (away > 10_000) { needsLogin = true; error = "Phiên đăng nhập đã hết"; return }
                return@repeat
            }
            away = 0
            val text = web.call("JSON.stringify(readDetail())")
            val json = text?.let { runCatching { JSONObject(it) }.getOrNull() }
            if (json?.optBoolean("ready") != true) { last = null; return@repeat }
            if (text == last) {
                val now = Detail.of(json)
                detail = now
                // Mở sẵn tệp chính: ưu tiên PDF đầu tiên.
                selected = now.files.indexOfFirst { it.type == "pdf" }.coerceAtLeast(0)
                return
            }
            last = text
        }
        error = "Chưa đọc được trang chi tiết"
    }

    suspend fun retry() { start(); load() }

    suspend fun openSelected(again: Boolean = false) {
        val index = selected
        val file = detail?.files?.getOrNull(index) ?: return
        val state = files[index]
        if (state != null && !(again && state is FileState.Failed)) return
        files[index] = FileState.Loading
        try {
            val saved = oneAtATime.withLock {
                val bytes = download(index, file.type)
                withContext(Dispatchers.IO) { Files.save(context, bytes, file.name, file.type) }
            }
            files[index] = FileState.Ready(saved)
        } catch (e: CancellationException) {
            files.remove(index)
            throw e
        } catch (e: Exception) {
            files[index] = FileState.Failed(e.message ?: "Không tải được tệp.")
        }
    }

    /**
     * Ba cách lấy tệp, từ nhanh tới chậm. App không đọc cookie: hai cách đầu và cuối do chính trang eGov tải,
     * cách giữa chỉ dùng cho địa chỉ tệp không cần đăng nhập.
     */
    private suspend fun download(index: Int, type: String): ByteArray {
        val inPage = "document.querySelector('.file-list')?.querySelectorAll('.file-item')[$index]?.querySelector('a.download-icon[href]')?.href"
        fetchInPage(inPage)?.let { if (isFile(it, type)) return it }
        clickAndFetch(index)?.let { if (isFile(it, type)) return it }
        if (type == "pdf") pdfFromViewer(index)?.let { if (Files.isPdf(it)) return it }
        throw FileError("eGov không trả về tệp.")
    }

    private fun isFile(bytes: ByteArray, type: String) = runCatching { Files.realType(bytes, type) }.isSuccess

    /** `address` là biểu thức JS cho ra địa chỉ tệp. */
    private suspend fun fetchInPage(address: String) = collect("""
        const url = $address;
        if (!url) return '';
        const get = async (credentials) => { const r = await fetch(url, { credentials }); if (!r.ok) throw r.status; return new Uint8Array(await r.arrayBuffer()); };
        let bytes;
        try { bytes = await get('include'); } catch { bytes = await get('omit'); }
        return encode(bytes);
    """, 90_000)

    private suspend fun clickAndFetch(index: Int): ByteArray? {
        val waiting = CompletableDeferred<String>()
        captured = waiting
        val address = try {
            if (web.call("String(downloadFile($index))") != "true") return null
            withTimeoutOrNull(10_000) { waiting.await() } ?: return null
        } finally { captured = null }
        return withContext(Dispatchers.IO) { runCatching { plainGet(address) }.getOrNull() }
    }

    /** Tải thẳng, không kèm cookie hay thông tin đăng nhập nào. */
    private fun plainGet(address: String): ByteArray? {
        if (!address.startsWith("https://")) return null
        val connection = URL(address).openConnection() as HttpURLConnection
        connection.connectTimeout = 15_000
        connection.readTimeout = 30_000
        return try { if (connection.responseCode == 200) connection.inputStream.use { it.readBytes() } else null } finally { connection.disconnect() }
    }

    /** Lấy PDF đang hiện trong trình xem pdf.js của trang (cùng nội dung người dùng nhìn thấy). */
    private suspend fun pdfFromViewer(index: Int) = collect("""
        const item = document.querySelector('.file-list')?.querySelectorAll('.file-item')[$index];
        if (!item) return '';
        const app = () => [...document.querySelectorAll('iframe')].map((f) => { try { return f.contentWindow.PDFViewerApplication; } catch { return null; } }).find((a) => a && a.pdfDocument);
        const wait = () => new Promise((r) => setTimeout(r, 500));
        const isOpen = (x) => x.classList.contains('is-active');
        // Lượt trước chưa mở xong thì không biết PDF sắp hiện là của tệp nào: thà báo lỗi còn hơn hiện nhầm.
        if (window.egovPending) return '';
        const current = [...item.parentElement.querySelectorAll('.file-item')].find(isOpen);
        const name = current && current.querySelector('.file-name-btn');
        // Trang đang tải dở một PDF khác thì đợi xong rồi mới chuyển tệp.
        if (current && current !== item && /\.pdf/i.test(name.title + ' ' + name.textContent)) {
          for (let i = 0; i < 40 && !app(); i++) await wait();
          if (!app()) return '';
        }
        const before = app()?.pdfDocument, open = isOpen(item);
        if (!open) item.querySelector('.file-name-btn').click();
        window.egovPending = true;
        let last = null, same = 0;
        for (let i = 0; i < 40; i++) {
          await wait();
          const doc = app()?.pdfDocument;
          // Chỉ nhận khi trang đã chuyển sang đúng tệp này và PDF đứng yên 2 giây.
          if (!doc || !isOpen(item) || (!open && doc === before)) { last = null; continue; }
          same = doc === last ? same + 1 : 0;
          last = doc;
          if (same < 4) continue;
          window.egovPending = false;
          return encode(await doc.getData());
        }
        return '';
    """, 45_000)

    /** Chạy đoạn JS bất đồng bộ trong trang rồi lấy kết quả base64 về từng khúc. */
    private suspend fun collect(body: String, limit: Long): ByteArray? {
        web.run("""(() => {
            const box = window.egovFile = { done: false, data: '' };
            const encode = (b) => { let t = ''; for (let k = 0; k < b.length; k += 32768) t += String.fromCharCode.apply(null, b.subarray(k, k + 32768)); return btoa(t); };
            (async () => { $body })().then((d) => { box.data = d; box.done = true; }, () => { box.done = true; });
            return '';
        })()""")
        val end = System.currentTimeMillis() + limit
        while (System.currentTimeMillis() < end) {
            delay(250)
            val size = web.run("window.egovFile ? (window.egovFile.done ? String(window.egovFile.data.length) : 'wait') : '0'") ?: continue
            if (size == "wait") continue
            val total = size.toInt()
            if (total == 0) return null
            val text = StringBuilder(total)
            while (text.length < total) {
                text.append(web.run("window.egovFile.data.substr(${text.length}, 2000000)")?.ifEmpty { null } ?: return null)
            }
            web.run("window.egovFile = null; ''")
            return withContext(Dispatchers.Default) { Base64.decode(text.toString(), Base64.DEFAULT) }
        }
        return null
    }

    /** Người dùng tự bấm tải tệp ngay trên trang eGov. */
    private fun openFromPage(address: String) {
        Model.scope.launch {
            try {
                val name = Uri.parse(address).lastPathSegment.orEmpty()
                val type = name.substringAfterLast('.', "").lowercase().takeIf { it.length in 2..5 } ?: ""
                val bytes = oneAtATime.withLock {
                    fetchInPage(JSONObject.quote(address)) ?: withContext(Dispatchers.IO) { runCatching { plainGet(address) }.getOrNull() }
                } ?: throw FileError("eGov không trả về tệp.")
                Files.openWith(context, withContext(Dispatchers.IO) { Files.save(context, bytes, name, type) })
            } catch (e: FileError) {
                Toast.makeText(context, e.message, Toast.LENGTH_LONG).show()
            }
        }
    }

    fun close() {
        web.stopLoading()
        (web.parent as? android.view.ViewGroup)?.removeView(web)
        web.destroy()
    }

    private inner class Client : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            // Lần chuyển trang ngay sau khi app bấm nút tải là địa chỉ tệp, không mở trong trang.
            return request.isForMainFrame && captured?.complete(request.url.toString()) == true
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (request.isForMainFrame && detail == null) this@DocumentModel.error = "Không tải được trang: ${webError(request.url, error)}"
        }

        override fun onReceivedSslError(view: WebView, handler: SslErrorHandler, error: SslError) {
            handler.cancel()
            if (detail == null) this@DocumentModel.error = sslError(error)
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            this@DocumentModel.error = "Trình duyệt nhúng bị Android đóng. Hãy mở lại văn bản."
            return true
        }
    }
}
