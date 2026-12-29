package com.canhan.egov

import android.content.Context
import android.content.Intent
import android.graphics.Paint
import android.graphics.pdf.PdfDocument
import android.util.Base64
import java.io.ByteArrayOutputStream

/** Dữ liệu bịa, chỉ dùng để kiểm thử và chụp ảnh giao diện trong bản DEBUG. */
object Demo {
    var status = false
    var info = false
    var file: Int? = null
    var filter = Filter.all
    private var open = false

    /** Tham số chạy: --es demo docIn, --es show doc|info|status|checking|loading|short, --ei file 0..3 */
    fun start(intent: Intent) {
        val tab = intent.getStringExtra("demo") ?: return
        val show = intent.getStringExtra("show")
        val now = System.currentTimeMillis()
        val lists = mapOf(Kind.docIn to docs, Kind.docOut to docs, Kind.meeting to meetings(now)).mapValues { (kind, items) ->
            Snapshot(items, mapOf(items[0].key(kind) to now))
        }
        Model.showDemo(AppData(lists, runs = listOf(Run(now - 9000, now, "Luôn chạy ngầm · Văn bản đến: 1 mới · Văn bản đi: 0 mới · Lịch họp: 0 mới"))))
        Model.tab = Kind.valueOf(tab)
        Model.lists.forEach { (kind, list) -> list.showDemo(docs, show == "loading" && kind == Model.tab) }
        if (show == "checking") Model.checking = Kind.docIn
        if (show == "short") filter = Filter.urgent
        status = show == "status"
        info = show == "info"
        open = show == "doc" || show == "info"
        if (intent.hasExtra("file")) file = intent.getIntExtra("file", 0)
    }

    fun page() = if (open) DocumentPage(docs[0], Kind.docIn) else null

    fun html(@Suppress("UNUSED_PARAMETER") context: Context) = if (open) html else null

    private fun doc(n: Int, title: String, unread: Boolean = false, urgency: String = "Thường", secret: Boolean = false) = Item(
        no = "%02d/VD-TEST".format(n), title = if (secret) "(Văn bản có độ mật, mở eGov để xem)" else title, secret = secret,
        issued = "%02d/01/2030".format(20 - n), serial = "${40 - n}", unread = unread, viewed = !unread,
        urgency = urgency, from = "Cơ quan Ví dụ", kind = "Công văn", signer = "Người Ký Mẫu")

    private val docs = listOf(
        doc(1, "V/v dữ liệu mẫu để kiểm tra giao diện, trích yếu dài hơn một dòng để xem cách xuống dòng", unread = true),
        doc(2, "Kế hoạch mẫu số hai", urgency = "Khẩn"), doc(3, "", unread = true, secret = true),
        doc(4, "Báo cáo mẫu về một nội dung bịa, dùng để thử danh sách có nhiều văn bản"),
        doc(5, "Thông báo mẫu số năm", unread = true, urgency = "Hỏa tốc"),
        doc(6, "Quyết định mẫu về việc ban hành một quy định không có thật, trích yếu rất dài để chắc chắn phải cắt bớt sau ba dòng khi hiện trên màn hình điện thoại, phần còn lại xem ở mục Thông tin"),
        doc(7, "Giấy mời mẫu số bảy"))

    private fun meetings(now: Long) = listOf(-3.0 to "Họp mẫu đã qua", 1.4 to "Họp thử nghiệm giao diện", 26.0 to "Họp mẫu ngày mai").map { (hours, title) ->
        val at = now + (hours * 3_600_000).toLong()
        Item(date = formatTime(at, "yyyy-MM-dd"), start = formatTime(at, "HH:mm"), end = formatTime(at + 3_600_000, "HH:mm"), title = title, place = "Phòng họp mẫu", host = "Người Chủ Trì Mẫu")
    }

    val html: String by lazy {
        val files = listOf("van-ban-mau.pdf" to pdf(), "phu-luc-mau.docx" to DOCX, "bieu-mau.xlsx" to XLSX, "loi.pdf" to Base64.encodeToString("<html>loi</html>".toByteArray(), Base64.NO_WRAP))
        val rows = files.joinToString("") { (name, data) ->
            "<div class='file-item'><button class='file-name-btn' title='2030/01/$name'><span class='file-name-text'>$name</span></button><div class='file-actions'><a class='download-icon' data-b='$data'>t</a></div></div>"
        }
        """
        <div class="card-body"><h5>CHI TIẾT VĂN BẢN</h5><table><tbody>
        <tr><th>Trích yếu:</th><td>V/v dữ liệu mẫu để kiểm tra giao diện</td></tr><tr><th>Số ký hiệu:</th><td>01/VD-TEST</td></tr>
        <tr><th>Tệp:</th><td><div class="file-list">$rows</div></td></tr>
        <tr><th>Người ký:</th><td>Người Ký Mẫu</td></tr><tr><th>Số đến:</th><td>15</td></tr><tr><th>Bút phê:</th><td> </td></tr>
        </tbody></table></div>
        <script>document.querySelectorAll('a').forEach((a) => a.href = URL.createObjectURL(new Blob([Uint8Array.from(atob(a.dataset.b), (c) => c.charCodeAt(0))])))</script>
        """
    }

    private fun pdf(): String {
        val pdf = PdfDocument()
        val paint = Paint().apply { textSize = 15f; isAntiAlias = true }
        for (n in 1..3) {
            val page = pdf.startPage(PdfDocument.PageInfo.Builder(595, 842, n).create())
            page.canvas.drawText("VĂN BẢN MẪU - TRANG $n", 60f, 80f, paint)
            for (line in 0..30) page.canvas.drawText("Nội dung bịa để thử trình đọc của app, dòng số ${line + 1}.", 60f, 120f + line * 22, paint)
            pdf.finishPage(page)
        }
        val out = ByteArrayOutputStream()
        pdf.writeTo(out)
        pdf.close()
        return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }

    private const val DOCX = "UEsDBBQAAAAIAOdMnF15bjPX7AAAAK0BAAATAAAAW0NvbnRlbnRfVHlwZXNdLnhtbH2Qy07DMBBFf8XyFsUOLBBCcbrgsQQW5QMse5JYtWcsjxvSv0dpSxeosL6Pc3W7zZKimKFwIDTyVrVSADryAUcjP7evzYMUXC16GwnByAOw3PTd9pCBxZIispFTrflRa3YTJMuKMuCS4kAl2cqKyqizdTs7gr5r23vtCCtgberaIfvuGQa7j1W8LBXwtKNAZCmeTsaVZaTNOQZnayDUM/pflOZMUAXi0cNTyHyzpCj1VcKq/A04595nKCV4EB+21DebwEj9RcVrT26fAKv6v+bKThqG4OCSX9tyIQfMAccU1UVJNuDPfn28u/8GUEsDBBQAAAAIAOdMnF2b/TfqsQAAACkBAAALAAAAX3JlbHMvLnJlbHONz8FqwzAQBNBfEXuv5eQQQrDsSwjkWtwPENLaFpV2hVZNnb/PJYc49NDrMLxhumFNUd2wSGAysGtaUEiOfaDZwNd4+TiCkmrJ28iEBu4oMPTdJ0ZbA5MsIYtaUyQxsNSaT1qLWzBZaTgjrSlOXJKt0nCZdbbu286o92170OXVgK2prt5AufodqPGe8T82T1NweGb3k5DqHxNvDVCjLTNWA79cvPbPuFlTBN13enOxfwBQSwMEFAAAAAgA50ycXWvXv5vGAAAA9AAAABEAAAB3b3JkL2RvY3VtZW50LnhtbEXOMU7EMBAF0KtY7okDBUJRku04wSJqY5skkmfGmvGSbE1BRcE5gAuQEi6SmyCHguZ9aaT/Ne1hgaieAstE2OnLqtYqoCM/4dDpu+PtxY1Wki16GwlDp89B9KFv58aTO0HArBaIKM3c6THn1BgjbgxgpaIUcIH4SAw2S0U8mJnYJyYXRCYcIJqrur42YCfUZfKB/LlkKnAh98dtfUnqntgr2L7eT+rnbVufVR639VNl/v7AcT+9uqo1pVDk3bT7N2r+H+5/AVBLAQIUABQAAAAIAOdMnF15bjPX7AAAAK0BAAATAAAAAAAAAAAAAACAAQAAAABbQ29udGVudF9UeXBlc10ueG1sUEsBAhQAFAAAAAgA50ycXZv9N+qxAAAAKQEAAAsAAAAAAAAAAAAAAIABHQEAAF9yZWxzLy5yZWxzUEsBAhQAFAAAAAgA50ycXWvXv5vGAAAA9AAAABEAAAAAAAAAAAAAAIAB9wEAAHdvcmQvZG9jdW1lbnQueG1sUEsFBgAAAAADAAMAuQAAAOwCAAAAAA=="
    private const val XLSX = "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"
}
