package com.canhan.egov

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.webkit.MimeTypeMap
import android.widget.Toast
import androidx.core.content.FileProvider
import java.io.File
import java.util.UUID

/** Tệp đính kèm chỉ nằm tạm trong bộ nhớ đệm, xoá khi mở app và khi mở văn bản khác. */
object Files {
    private fun folder(context: Context) = File(context.cacheDir, "files")

    fun clear(context: Context) { folder(context).deleteRecursively() }

    /** Đặt tên tệp đúng như trên eGov để người nhận dễ nhận ra; giữ đuôi thật của tệp. */
    fun save(context: Context, bytes: ByteArray, name: String, type: String): File {
        val real = realType(bytes, type)
        val folder = File(folder(context), UUID.randomUUID().toString()).apply { mkdirs() }
        return File(folder, fileName(name, real)).apply { writeBytes(bytes) }
    }

    fun fileName(name: String, type: String): String {
        var base = name.substringAfterLast('/').substringAfterLast('\\').filter { it >= ' ' && it !in ":*?\"<>|" }.trim().trimStart('.')
        if (type.isNotEmpty() && base.lowercase().endsWith(".$type")) base = base.dropLast(type.length + 1)
        // Tên tệp tối đa 255 byte, chữ có dấu chiếm nhiều byte.
        while (base.toByteArray().size > 200) base = base.dropLast(1)
        base = base.ifEmpty { "van-ban" }
        return if (type.isEmpty()) base else "$base.$type"
    }

    /** Kiểm tra đúng là tệp chứ không phải trang báo lỗi. */
    fun realType(bytes: ByteArray, type: String): String {
        if (isPdf(bytes)) return "pdf"
        val isText = type in listOf("txt", "csv", "xml", "html", "htm", "json", "svg")
        val first = bytes.firstOrNull()?.toInt()?.toChar()
        if (first == null || (!isText && (first == '<' || first == '{'))) throw FileError("eGov trả về thông báo lỗi thay vì tệp.")
        return type
    }

    fun isPdf(bytes: ByteArray) = bytes.size > 4 && String(bytes, 0, 4, Charsets.ISO_8859_1) == "%PDF"

    private fun intent(context: Context, file: File, action: String): Intent {
        val uri = FileProvider.getUriForFile(context, "com.canhan.egov.files", file)
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream"
        return Intent(action).apply {
            if (action == Intent.ACTION_SEND) { type = mime; putExtra(Intent.EXTRA_STREAM, uri) } else setDataAndType(uri, mime)
            clipData = ClipData.newRawUri(file.name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
    }

    /** Chỉ gửi khi người dùng tự bấm và tự chọn nơi nhận. */
    fun share(context: Context, file: File) = context.startActivity(Intent.createChooser(intent(context, file, Intent.ACTION_SEND), "Chia sẻ tệp"))

    fun openWith(context: Context, file: File) {
        try { context.startActivity(intent(context, file, Intent.ACTION_VIEW)) } catch (_: ActivityNotFoundException) {
            Toast.makeText(context, "Máy chưa có ứng dụng mở tệp .${file.extension}", Toast.LENGTH_LONG).show()
        }
    }
}

class FileError(message: String) : Exception(message)
