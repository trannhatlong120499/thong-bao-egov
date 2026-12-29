package com.canhan.egov

import android.util.Xml
import org.xmlpull.v1.XmlPullParser
import java.io.ByteArrayInputStream
import java.io.File
import java.util.zip.ZipFile

/**
 * Xem nhanh Word (.docx) và Excel (.xlsx) ngay trong app: chữ, bảng, đậm nghiêng, căn lề.
 * Android không có sẵn trình xem Office; hình vẽ và bố cục phức tạp thì mở bằng ứng dụng khác.
 */
object Office {
    private const val MAX_ROWS = 2000
    private const val MAX_COLUMNS = 60

    fun canPreview(file: File) = file.extension.lowercase() in listOf("docx", "xlsx")

    /** HTML không có mã chạy; null nếu không đọc được. */
    fun html(file: File): String? = runCatching {
        ZipFile(file).use { zip ->
            val body = if (file.extension.lowercase() == "docx") word(zip.xml("word/document.xml")!!) else excel(zip)
            "<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><style>$STYLE</style>$body"
        }
    }.getOrNull()

    private const val STYLE = "body{font:16px/1.5 'Times New Roman',serif;margin:16px;background:#fff;color:#000;overflow-wrap:anywhere}" +
        "p{margin:0 0 8px;min-height:1em}table{border-collapse:collapse;margin:8px 0}td{border:1px solid #999;padding:4px 6px;vertical-align:top}" +
        "td p{margin:0}h3{font:600 15px sans-serif;margin:16px 0 4px}.x td{font:13px sans-serif;overflow-wrap:normal;max-width:320px}"

    private fun ZipFile.xml(name: String): XmlPullParser? = getEntry(name)?.let { entry ->
        // Chặn tệp nén độc hại phình ra quá lớn.
        if (entry.size > 60_000_000) error("Tệp quá lớn")
        Xml.newPullParser().apply {
            setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, true)
            setInput(ByteArrayInputStream(getInputStream(entry).use { it.readBytes() }), null)
        }
    }

    private fun XmlPullParser.attr(name: String): String? =
        (0 until attributeCount).firstOrNull { getAttributeName(it) == name }?.let(::getAttributeValue)

    private fun escape(text: String) = text.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

    private inline fun XmlPullParser.each(start: (String) -> Unit, end: (String) -> Unit, text: (String) -> Unit) {
        while (true) {
            when (next()) {
                XmlPullParser.START_TAG -> start(name)
                XmlPullParser.END_TAG -> end(name)
                XmlPullParser.TEXT -> text(this.text)
                XmlPullParser.END_DOCUMENT -> return
            }
        }
    }

    private fun word(xml: XmlPullParser): String {
        val out = StringBuilder()
        var inText = false; var bold = false; var italic = false; var align = ""; var opened = false; var span = 1; var cellOpen = true; var hidden = 0
        fun on() = xml.attr("val") !in listOf("0", "false", "none")
        fun paragraph() { if (!opened) { out.append(if (align.isEmpty()) "<p>" else "<p style='text-align:$align'>"); opened = true } }
        // Ô bảng chỉ mở khi gặp nội dung đầu tiên của nó, vì lúc đó mới biết gộp mấy cột.
        fun cell() { if (!cellOpen) { out.append("<td colspan=$span>"); cellOpen = true } }
        xml.each({ tag ->
            when (tag) {
                // Chữ đã xoá, và bản dự phòng của khung hình trùng nội dung.
                "del", "Fallback" -> hidden++
                "p" -> { cell(); align = ""; opened = false }
                "jc" -> align = when (xml.attr("val")) { "center" -> "center"; "right", "end" -> "right"; "both" -> "justify"; else -> "" }
                "r" -> { bold = false; italic = false }
                "b" -> bold = on()
                "i" -> italic = on()
                "t" -> inText = true
                "tab" -> if (opened) out.append("&emsp;")
                "br", "cr" -> { paragraph(); out.append("<br>") }
                "tbl" -> { cell(); out.append("<table>") }
                "tr" -> out.append("<tr>")
                "tc" -> { span = 1; cellOpen = false }
                "gridSpan" -> span = xml.attr("val")?.toIntOrNull()?.coerceIn(1, 100) ?: 1
            }
        }, { tag ->
            when (tag) {
                "del", "Fallback" -> hidden--
                "p" -> { paragraph(); out.append("</p>"); opened = false }
                "t" -> inText = false
                "tbl" -> out.append("</table>")
                "tr" -> out.append("</tr>")
                "tc" -> { cell(); out.append("</td>"); cellOpen = true }
            }
        }, { text ->
            if (inText && hidden == 0) {
                paragraph()
                var run = escape(text)
                if (bold) run = "<b>$run</b>"
                if (italic) run = "<i>$run</i>"
                out.append(run)
            }
        })
        return out.toString()
    }

    private fun excel(zip: ZipFile): String {
        val shared = ArrayList<String>()
        zip.xml("xl/sharedStrings.xml")?.let { xml ->
            val now = StringBuilder(); var inText = false; var phonetic = false
            xml.each({ if (it == "si") now.clear() else if (it == "t") inText = true else if (it == "rPh") phonetic = true },
                { if (it == "si") shared += now.toString() else if (it == "t") inText = false else if (it == "rPh") phonetic = false },
                { if (inText && !phonetic) now.append(it) })
        }
        val dates = dateStyles(zip)
        val names = ArrayList<String>()
        zip.xml("xl/workbook.xml")?.let { xml -> xml.each({ if (it == "sheet") names += xml.attr("name").orEmpty() }, {}, {}) }
        val out = StringBuilder("<div class=x>")
        val sheets = zip.entries().asSequence().map { it.name }.filter { Regex("xl/worksheets/sheet\\d+\\.xml").matches(it) }
            .sortedBy { it.filter(Char::isDigit).toInt() }.toList()
        sheets.forEachIndexed { index, path ->
            out.append("<h3>").append(escape(names.getOrNull(index) ?: "Trang ${index + 1}")).append("</h3><table>")
            sheet(zip.xml(path)!!, shared, dates, out)
            out.append("</table>")
        }
        return out.append("</div>").toString()
    }

    private fun sheet(xml: XmlPullParser, shared: List<String>, dates: Set<Int>, out: StringBuilder) {
        var rows = 0; var column = 0; var type = ""; var style = 0; var inValue = false
        val value = StringBuilder()
        xml.each({ tag ->
            when (tag) {
                "row" -> { rows++; column = 0; if (rows <= MAX_ROWS) out.append("<tr>") }
                "c" -> {
                    val at = xml.attr("r").orEmpty().takeWhile(Char::isLetter).fold(0) { n, c -> n * 26 + (c.uppercaseChar() - 'A' + 1) }
                    // Ô trống không có trong tệp nên phải tự chèn cho thẳng cột.
                    while (column < minOf(at - 1, MAX_COLUMNS)) { if (rows <= MAX_ROWS) out.append("<td>"); column++ }
                    type = xml.attr("t").orEmpty(); style = xml.attr("s")?.toIntOrNull() ?: 0; value.clear()
                }
                "v", "t" -> inValue = true
            }
        }, { tag ->
            when (tag) {
                "v", "t" -> inValue = false
                "c" -> {
                    if (rows <= MAX_ROWS && column < MAX_COLUMNS) out.append("<td>").append(escape(shownValue(value.toString(), type, style in dates, shared)))
                    column++
                }
                "row" -> if (rows <= MAX_ROWS) out.append("</tr>")
            }
        }, { if (inValue) value.append(it) })
        if (rows > MAX_ROWS) out.append("<tr><td>Chỉ hiện $MAX_ROWS dòng đầu. Mở bằng ứng dụng khác để xem hết.")
    }

    private fun shownValue(raw: String, type: String, isDate: Boolean, shared: List<String>): String {
        if (type == "s") return raw.trim().toIntOrNull()?.let(shared::getOrNull).orEmpty()
        if (type == "b") return if (raw == "1") "TRUE" else "FALSE"
        if (type.isNotEmpty() && type != "n") return raw
        val number = raw.toDoubleOrNull() ?: return raw
        if (isDate && number in 1.0..2_958_465.0) {
            val at = ((number - 25569) * 86_400_000).toLong()
            return java.text.SimpleDateFormat(if (number % 1 == 0.0) "dd/MM/yyyy" else "dd/MM/yyyy HH:mm", java.util.Locale.US)
                .apply { timeZone = java.util.TimeZone.getTimeZone("UTC") }.format(at)
        }
        // Bỏ sai số nhị phân kiểu 0.30000000000000004.
        return java.math.BigDecimal(number).round(java.math.MathContext(12)).stripTrailingZeros().toPlainString()
    }

    /** Các kiểu ô là ngày tháng: Excel lưu ngày thành số. */
    private fun dateStyles(zip: ZipFile): Set<Int> {
        val custom = HashSet<Int>()
        val dates = HashSet<Int>()
        var inCells = false; var index = 0
        zip.xml("xl/styles.xml")?.let { xml ->
            xml.each({ tag ->
                when (tag) {
                    "numFmt" -> {
                        val code = xml.attr("formatCode").orEmpty().lowercase().replace(Regex("\"[^\"]*\"|\\[[^\\]]*\\]|\\\\."), "")
                        if (code.any { it == 'd' || it == 'y' }) xml.attr("numFmtId")?.toIntOrNull()?.let(custom::add)
                    }
                    "cellXfs" -> inCells = true
                    "xf" -> if (inCells) {
                        val id = xml.attr("numFmtId")?.toIntOrNull() ?: 0
                        if (id in 14..17 || id == 22 || id in custom) dates += index
                        index++
                    }
                }
            }, { if (it == "cellXfs") inCells = false }, {})
        }
        return dates
    }
}
