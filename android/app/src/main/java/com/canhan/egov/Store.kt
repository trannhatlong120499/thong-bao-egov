package com.canhan.egov

import android.content.Context
import android.util.AtomicFile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.File

/** Tệp JSON trong vùng riêng của app (Android mã hoá sẵn), nằm ở thư mục không bao giờ được sao lưu. */
class Store(context: Context, name: String = "egov") {
    private val folder = File(context.noBackupFilesDir, name)
    private val lock = Mutex()
    /** Tăng khi xoá dữ liệu, để lượt tải bắt đầu từ trước không ghi lại dữ liệu cũ. */
    @Volatile var generation = 0; private set

    fun loadData(): AppData = read("data") { AppData.of(it) } ?: AppData()
    /** `latest` được hỏi lúc ghi, để nhiều lần lưu sát nhau không ghi đè bản mới bằng bản cũ. */
    suspend fun saveData(generation: Int, latest: () -> AppData) = write("data", generation) { latest().json() }

    suspend fun loadList(kind: Kind): SavedList? = withContext(Dispatchers.IO) { lock.withLock { read("list-${kind.name}") { SavedList.of(it) } } }
    suspend fun saveList(kind: Kind, list: SavedList, generation: Int) = write("list-${kind.name}", generation) { list.json() }

    fun deleteAll() {
        generation++
        folder.listFiles()?.forEach { it.delete() }
    }

    private fun <T> read(name: String, parse: (JSONObject) -> T): T? =
        runCatching { parse(JSONObject(String(AtomicFile(File(folder, "$name.json")).readFully()))) }.getOrNull()

    private suspend fun write(name: String, mine: Int, json: () -> JSONObject) = withContext(Dispatchers.IO) {
        lock.withLock {
            if (mine != generation) return@withLock
            folder.mkdirs()
            val file = AtomicFile(File(folder, "$name.json"))
            val out = file.startWrite()
            try {
                out.write(json().toString().toByteArray())
                file.finishWrite(out)
                if (mine != generation) file.delete()
            } catch (e: Exception) {
                file.failWrite(out)
                throw e
            }
        }
    }
}
