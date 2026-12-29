package com.canhan.egov

import android.webkit.WebView
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Việc một danh sách đang làm, để phủ khung tải lên cả màn hình. */
data class LoadState(val title: String, val loaded: Int = 0, val total: Int = 0, val remaining: Long? = null, val firstTime: Boolean = false)

/**
 * Toàn bộ văn bản. eGov xếp văn bản chưa xem lên trước, nên phải có hết các trang rồi mới xếp theo ngày được.
 * Lần đầu tải hết (có thể hàng nghìn) và lưu trên máy; các lần sau hiện ngay rồi chỉ tải phần mới.
 */
class FullList(val kind: Kind, private val store: Store, val reader: Reader) {
    var items by mutableStateOf<List<Item>>(emptyList()); private set
    var total by mutableIntStateOf(0); private set
    /** Số văn bản đã đọc trong lượt tải đang chạy. */
    var loaded by mutableIntStateOf(0); private set
    var remaining by mutableStateOf<Long?>(null); private set
    /** Đang tải hết danh sách (không phải chỉ xem có gì mới). */
    var loadingAll by mutableStateOf(false); private set
    /** Đã có toàn bộ danh sách. */
    var complete by mutableStateOf(false); private set
    var busy by mutableStateOf(false); private set
    var error by mutableStateOf<String?>(null); private set
    var needsLogin by mutableStateOf(false); private set
    var term by mutableStateOf(""); private set
    var field by mutableStateOf(Field.all); private set

    private var saved: SavedList? = null
    /** Đã đối chiếu với eGov từ khi mở app. */
    var synced = false; private set
    /** Người dùng tự bấm tải lại toàn bộ. */
    private var forced by mutableStateOf(false)
    private var restored = false
    private var absorbedAt: Long? = null
    /** Chỗ dở của lượt tải hết bị lỗi giữa chừng, để Thử lại thì tải tiếp. */
    private var resume: Pair<ListSync, Int>? = null
    /** Tăng khi xoá dữ liệu hoặc khi có yêu cầu mới, để lượt đang tải dở dừng lại. */
    private var epoch = 0
    /** WebView đang giữ một từ khoá tìm. */
    private var searched = false
    /** WebView đã mở được danh sách ít nhất một lần. */
    private var opened = false

    val isEmpty get() = items.isEmpty() && !complete

    /** Việc cần phủ khung tải. Đã có đủ danh sách thì đối chiếu lặng lẽ, vẫn xem được bình thường. */
    val loadState: LoadState?
        get() = when {
            !busy || (complete && term.isEmpty() && !forced) -> null
            term.isNotEmpty() -> LoadState("Đang tìm trên eGov")
            !loadingAll || loaded == 0 -> LoadState("Đang cập nhật ${kind.label.lowercase()}", firstTime = !complete)
            else -> LoadState("Đang tải ${kind.label.lowercase()}", loaded, total, remaining, !complete)
        }

    /** Hiện danh sách đã lưu từ lần trước. */
    suspend fun restore() {
        if (restored) return
        val started = epoch
        val list = store.loadList(kind)
        if (restored || started != epoch) return
        restored = true
        if (list == null || complete) return
        saved = list
        complete = true
        total = list.items.size
        if (term.isEmpty()) items = list.items
    }

    fun reset() {
        epoch++
        saved = null; resume = null; synced = false; restored = true; absorbedAt = null; opened = false; searched = false
        items = emptyList(); total = 0; loaded = 0; term = ""; field = Field.all
        complete = false; error = null; needsLogin = false
        if (!busy) reader.unload()
    }

    /** Lượt kiểm tra vừa đọc xong: gộp vào nếu đã đối chiếu, chưa thì đối chiếu. */
    suspend fun checked(snapshot: Snapshot?) {
        if (synced && error == null) return absorb(snapshot)
        if (!catchUp(snapshot)) reload()
    }

    /** Thêm hoặc thay các văn bản vừa đọc ở lượt kiểm tra, không làm mất chỗ đang cuộn. */
    private suspend fun absorb(snapshot: Snapshot?) {
        val old = saved
        // Mỗi lượt kiểm tra chỉ gộp một lần, kẻo dấu "chưa xem" cũ hiện lại.
        if (snapshot == null || old == null || snapshot.updatedAt == absorbedAt) return
        absorbedAt = snapshot.updatedAt
        val all = withContext(Dispatchers.Default) { ItemMerger(kind, old.items).apply { add(snapshot.items) }.items.newestFirst() }
        if (saved !== old) return
        saved = old.copy(items = all)
        if (term.isEmpty()) { items = all; total = maxOf(total, all.size) }
    }

    /** Lượt kiểm tra vừa đọc trang đầu của chính danh sách này: khớp tổng số thì khỏi mở eGov lần nữa. */
    suspend fun catchUp(snapshot: Snapshot?): Boolean {
        val old = saved
        val count = snapshot?.total
        if (busy || term.isNotEmpty() || old == null || count == null || old.isOld()) return false
        val sync = ListSync(kind, old.items, old.gap)
        sync.add(snapshot.items, count)
        if (!sync.hasEverything) return false
        val all = sync.updated()
        saved = old.copy(items = all)
        items = all
        total = all.size
        synced = true
        error = null
        absorbedAt = snapshot.updatedAt
        save(store.generation)
        return true
    }

    /** Mở xem thì eGov tự ghi nhận đã xem; đổi ngay trên danh sách, khỏi tải lại. */
    fun markViewed(item: Item) {
        val id = item.listId(kind)
        fun List<Item>.marked(): List<Item> {
            val i = indexOfFirst { it.listId(kind) == id }
            if (i < 0 || !this[i].unread) return this
            return toMutableList().also { it[i] = it[i].copy(unread = false, viewed = true) }
        }
        items = items.marked()
        saved = saved?.let { it.copy(items = it.items.marked()) } ?: return
        val generation = store.generation
        Model.scope.launch { save(generation) }
    }

    private suspend fun save(generation: Int) {
        saved?.let { runCatching { store.saveList(kind, it, generation) } }
    }

    /** `everything`: tải lại từ đầu dù đã có danh sách. `load` chỉ được thay khi kiểm thử. */
    suspend fun reload(everything: Boolean = false, load: ((WebView) -> Unit)? = null) {
        val text = term
        val where = field
        run(everything) {
            // Trang web còn nhớ từ khoá cũ thì xoá đi trước khi đọc toàn bộ.
            val first = reader.firstPage(kind, load)
            when {
                text.isNotEmpty() -> reader.search(kind, text, where).also { searched = true }
                !searched -> first
                else -> reader.search(kind, "").also { searched = false }
            }
        }
    }

    /** Tìm bằng ô tìm kiếm của eGov. Bỏ tìm thì hiện lại ngay danh sách đầy đủ. */
    suspend fun search(newTerm: String, newField: Field) {
        val text = newTerm.trim()
        if (text == term && (newField == field || text.isEmpty())) return
        epoch++
        val mine = epoch
        term = text
        field = newField
        error = null
        items = if (text.isEmpty()) saved?.items.orEmpty() else emptyList()
        total = items.size
        if (text.isEmpty() && complete) return
        while (busy) delay(200)
        if (mine != epoch) return
        if (text.isEmpty() || !opened) return reload()
        searched = true
        resume = null
        run { reader.search(kind, text, newField) }
    }

    private suspend fun run(everything: Boolean = false, first: suspend () -> PageResult) {
        if (busy) return
        forced = everything
        busy = true
        error = null
        needsLogin = false
        loaded = 0
        remaining = null
        // Tách khỏi màn hình đang gọi, vì màn hình có thể đóng giữa chừng.
        Model.scope.launch {
            try { load(everything, first) } finally { busy = false; loadingAll = false; remaining = null }
        }.join()
    }

    private suspend fun load(everything: Boolean, first: suspend () -> PageResult) {
        val started = epoch
        val full = term.isEmpty()
        val generation = store.generation
        // Có danh sách còn mới thì chỉ đọc phần thay đổi.
        val base = saved?.takeIf { full && !everything && !it.isOld() }
        var sync = ListSync(kind, base?.items.orEmpty(), base?.gap ?: 0)
        var page = 0
        try {
            val left = resume
            resume = null
            var result: PageResult
            if (full && base == null && !everything && left != null && !searched) {
                sync = left.first
                page = left.second
                result = next(page)
            } else {
                result = first()
            }
            opened = true
            val begin = System.currentTimeMillis()
            val already = sync.read.size
            while (true) {
                if (started != epoch) return
                sync.add(result.items.orEmpty(), result.total)
                page = result.page
                loaded = sync.read.size
                total = sync.total
                if (full && sync.isUpToDate) {
                    saved = SavedList(sync.updated(), base?.gap ?: 0, base?.fullAt ?: System.currentTimeMillis())
                    break
                }
                if (full) loadingAll = base == null || sync.pageCount >= 3
                // Đã có danh sách đầy đủ thì giữ nguyên trên màn hình tới khi tải xong bản mới.
                if (!full || !complete) {
                    val read = sync.read.toList()
                    items = withContext(Dispatchers.Default) { read.newestFirst() }
                }
                if (!result.hasNext) {
                    if (full) saved = SavedList(sync.read.newestFirst(), total - loaded, System.currentTimeMillis())
                    break
                }
                val done = loaded - already
                if (sync.pageCount >= 3 && done > 200) remaining = (System.currentTimeMillis() - begin) * (total - loaded) / (done - 200)
                result = next(page)
            }
            val all = saved?.items
            if (!full || all == null || started != epoch) return
            items = all
            total = all.size
            complete = true
            synced = true
            restored = true
            save(generation)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (started != epoch) return
            if (full && base == null && page > 0 && e !is ReadError.NeedLogin) resume = sync to page
            if (e is ReadError.NeedLogin) needsLogin = true
            error = if (page > 0 && resume != null) "Bị gián đoạn khi đã tải ${loaded.grouped} / ${total.grouped}. Bấm Thử lại để tải tiếp." else e.message
        }
    }

    /** Mạng chập chờn hoặc vừa rời app rồi quay lại thì thử thêm vài lần trước khi báo lỗi. */
    private suspend fun next(page: Int): PageResult {
        repeat(2) {
            try { return reader.nextPage(kind, page) } catch (_: ReadError.Timeout) {}
        }
        return reader.nextPage(kind, page)
    }

    fun showDemo(list: List<Item>, loading: Boolean) {
        items = list; total = list.size; complete = !loading; restored = true; synced = true
        if (loading) { busy = true; loadingAll = true; loaded = 2400; total = 6800; remaining = 72_000 }
    }
}
