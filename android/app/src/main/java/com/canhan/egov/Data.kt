package com.canhan.egov

import org.json.JSONArray
import org.json.JSONObject
import java.text.Normalizer
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.TimeZone
import kotlin.math.ceil

enum class Kind(val label: String, val path: String, private val query: String, val js: String) {
    docIn("Văn bản đến", "/document/xem-den-index", "?type=all", "readDocs"),
    docOut("Văn bản đi", "/document/xem-di-index", "?type=vanbandi", "readDocs"),
    meeting("Lịch họp", "/home/default/1", "", "readSchedule");

    val url get() = EGov.BASE + path + query
}

object EGov {
    const val HOST = "egov1.laocai.gov.vn"
    const val BASE = "https://$HOST"
    const val LOGIN_PATH = "/account/login"
    val zone: TimeZone = TimeZone.getTimeZone("Asia/Ho_Chi_Minh")
}

/** Một dòng do reader.js trả về; văn bản và cuộc họp dùng chung, trường nào thiếu thì để trống. */
data class Item(
    val no: String = "", val title: String = "", val issued: String = "", val received: String = "",
    val urgency: String = "", val from: String = "", val kind: String = "", val signer: String = "",
    val date: String = "", val start: String = "", val end: String = "", val host: String = "",
    val place: String = "", val people: String = "", val link: String = "", val serial: String = "",
    val secret: Boolean = false, val unread: Boolean = false, val viewed: Boolean = false,
) {
    /** Ngày nhận (hoặc ban hành) kèm giờ phút nếu có: yyyymmddHHMM; 0 nếu không rõ. */
    val sortKey: Long = dateKey(received) ?: dateKey(issued) ?: 0
    val day: Long get() = sortKey / 10000
    private val folded by lazy(LazyThreadSafetyMode.PUBLICATION) {
        listOf(no, serial, title, issued, received, urgency, from, kind, signer, date.dayMonthYear, start, host, place, people)
            .joinToString(" ").folded
    }

    fun key(source: Kind) =
        if (source == Kind.meeting) listOf(date, start, title, place).joinToString("|")
        else listOf(no, issued, if (secret) "" else title).joinToString("|")

    fun listId(source: Kind) = link.ifEmpty { key(source) }

    /** Trang chi tiết trên eGov; null nếu dữ liệu chưa có liên kết hợp lệ. */
    val documentUrl: String? get() = if (link.startsWith("/document/")) EGov.BASE + link else null

    val isUrgent get() = urgency.lowercase() !in listOf("", "thường", "bình thường")

    /** Đúng ngày dùng để xếp: ngày nhận, không có thì ngày ban hành. */
    val shownDay get() = received.ifEmpty { issued }.split(" ").firstOrNull { '/' in it } ?: ""

    /** Giờ bắt đầu theo giờ Việt Nam (mili giây); null nếu trang không ghi rõ ngày giờ. */
    val startAt: Long? get() = timeAt(start)
    private val endAt: Long? get() = timeAt(end)

    private fun timeAt(time: String): Long? {
        val d = date.split("-").mapNotNull { it.toIntOrNull() }
        val t = time.split(":").mapNotNull { it.toIntOrNull() }
        if (d.size != 3 || t.size != 2) return null
        return GregorianCalendar(EGov.zone).apply { clear(); set(d[0], d[1] - 1, d[2], t[0], t[1]) }.timeInMillis
    }

    /** "Đang diễn ra", "Còn 45 phút"…; null nếu đã qua hoặc không rõ giờ. */
    fun timeLeft(now: Long): String? {
        val at = startAt ?: return null
        val minutes = ceil((at - now) / 60_000.0).toInt()
        return when {
            minutes <= 0 -> if ((endAt ?: (at + 3_600_000)) > now) "Đang diễn ra" else null
            minutes < 60 -> "Còn $minutes phút"
            minutes < 24 * 60 -> "Còn ${minutes / 60} giờ" + if (minutes % 60 > 0) " ${minutes % 60} phút" else ""
            else -> "Còn ${minutes / (24 * 60)} ngày"
        }
    }

    fun matches(query: String, field: Field = Field.all): Boolean {
        val words = query.folded.split(' ').filter { it.isNotEmpty() }
        if (words.isEmpty()) return true
        val text = when (field) {
            Field.all -> folded
            Field.title -> title.folded
            Field.serial -> serial.folded
            Field.number -> no.folded
        }
        return words.all { it in text }
    }

    fun json(): JSONObject = JSONObject().also { o ->
        for ((k, v) in listOf("no" to no, "title" to title, "issued" to issued, "received" to received, "urgency" to urgency,
            "from" to from, "kind" to kind, "signer" to signer, "date" to date, "start" to start, "end" to end, "host" to host,
            "place" to place, "people" to people, "link" to link, "serial" to serial)) if (v.isNotEmpty()) o.put(k, v)
        for ((k, v) in listOf("secret" to secret, "unread" to unread, "viewed" to viewed)) if (v) o.put(k, true)
    }

    companion object {
        fun of(o: JSONObject): Item {
            fun s(k: String) = if (o.isNull(k)) "" else o.optString(k)
            return Item(s("no"), s("title"), s("issued"), s("received"), s("urgency"), s("from"), s("kind"), s("signer"),
                s("date"), s("start"), s("end"), s("host"), s("place"), s("people"), s("link"), s("serial"),
                o.optBoolean("secret"), o.optBoolean("unread"), o.optBoolean("viewed"))
        }

        /** Đọc "20/01/2030 08:05" bằng một lượt quét, vì phải làm cho hàng nghìn văn bản. */
        private fun dateKey(text: String): Long? {
            var a = 0; var b = 0; var number = 0; var digits = 0
            var mark = ' '; var before = ' '
            var day = 0L; var time = 0; var hasTime = false
            for (c in text + " ") {
                if (c in '0'..'9') { number = minOf(number * 10 + (c - '0'), 9_999_999); digits++; continue }
                if (digits > 0) {
                    if (mark == '/' && before == '/' && digits == 4 && day == 0L) day = number * 10000L + b * 100 + a
                    if (mark == ':' && !hasTime) { time = b * 100 + number; hasTime = true }
                    a = b; b = number; before = mark; mark = c
                } else { mark = ' '; before = ' ' }
                number = 0; digits = 0
            }
            return if (day > 0) day * 10000 + time else null
        }
    }
}

enum class Field {
    all, title, serial, number;

    fun label(kind: Kind) = when (this) {
        all -> "Tất cả"
        title -> "Trích yếu"
        serial -> if (kind == Kind.docIn) "Số đến" else "Số đi"
        number -> "Số ký hiệu"
    }

    /** Tên cột trên eGov; để trống thì dùng ô tìm nhanh. */
    fun column(kind: Kind) = if (this == all) "" else label(kind).lowercase()
}

/** Bỏ dấu và chữ hoa để gõ "van ban" vẫn tìm ra "Văn bản". */
val String.folded: String
    get() = Normalizer.normalize(this, Normalizer.Form.NFD)
        .filter { Character.getType(it) != Character.NON_SPACING_MARK.toInt() }.lowercase().replace('đ', 'd')

/** "2026-01-31" -> "31/01/2026" */
val String.dayMonthYear: String get() = split("-").reversed().joinToString("/")

val Int.grouped: String get() = "%,d".format(java.util.Locale.US, this).replace(',', '.')

/** Ngày gần nhất trước; cùng ngày thì số đi/số đến lớn trước; không có ngày thì xuống cuối. */
fun List<Item>.newestFirst(): List<Item> =
    map { it to (it.serial.toLongOrNull() ?: 0) }
        .sortedWith(compareByDescending<Pair<Item, Long>> { it.first.sortKey }.thenByDescending { it.second }).map { it.first }

fun List<Item>.json() = JSONArray().also { a -> forEach { a.put(it.json()) } }
fun JSONArray.items(): List<Item> = List(length()) { Item.of(getJSONObject(it)) }

/** Lần đọc gần nhất của một danh sách và những mục đã từng thấy. */
data class Snapshot(
    val items: List<Item> = emptyList(),
    /** Khoá -> lúc thấy lần đầu (mili giây); 0 là đã có từ lần ghi nhớ đầu tiên. */
    val seen: Map<String, Long> = emptyMap(),
    val updatedAt: Long = System.currentTimeMillis(),
    /** Tổng số văn bản eGov ghi lúc đọc, để biết danh sách đầy đủ có thiếu gì không. */
    val total: Int? = null,
) {
    fun isNew(item: Item, kind: Kind, now: Long = System.currentTimeMillis()): Boolean {
        val at = seen[item.key(kind)] ?: 0
        return at > 0 && now - at < 24 * 3_600_000
    }

    fun json(): JSONObject = JSONObject().put("items", items.json()).put("seen", JSONObject(seen)).put("updatedAt", updatedAt).put("total", total)

    companion object {
        fun of(o: JSONObject): Snapshot {
            val seen = o.getJSONObject("seen")
            return Snapshot(o.getJSONArray("items").items(), seen.keys().asSequence().associateWith { seen.getLong(it) },
                o.getLong("updatedAt"), if (o.isNull("total")) null else o.getInt("total"))
        }

        /** Gộp lần đọc mới vào bản cũ. Lần đầu (old == null) chỉ ghi nhớ, không có mục mới. */
        fun merge(old: Snapshot?, items: List<Item>, kind: Kind, now: Long, total: Int? = null): Pair<Snapshot, List<Item>> {
            // Số dòng mỗi trang vừa được tăng (10 lên 200) thì cả loạt văn bản cũ hiện ra: cũng chỉ ghi nhớ.
            val silent = old == null || (kind != Kind.meeting && items.size > old.items.size + 20)
            var seen = HashMap(old?.seen ?: emptyMap())
            val fresh = ArrayList<Item>()
            // Văn bản đã đọc rời danh sách thì văn bản cũ hơn dồn lên: nằm sau mục đã biết cuối cùng
            // và cũ ngày hơn mục đó. Đó không phải văn bản mới.
            val lastKnown = if (kind == Kind.meeting) -1 else items.indexOfLast { it.key(kind) in seen }
            items.forEachIndexed { index, item ->
                val key = item.key(kind)
                if (key in seen) return@forEachIndexed
                seen[key] = if (silent) 0 else now
                if (silent) return@forEachIndexed
                val slidUp = lastKnown in 0 until index && item.day > 0 && item.day < items[lastKnown].day
                // Văn bản đã xem trên eGov thì không còn là mới, dù app thấy lần đầu.
                if (kind != Kind.meeting && (item.viewed || slidUp)) { seen[key] = 0; return@forEachIndexed }
                if (kind == Kind.meeting && (item.startAt ?: Long.MAX_VALUE) <= now) return@forEachIndexed
                fresh += item
            }
            if (seen.size > 3000) {
                val keep = items.mapTo(HashSet()) { it.key(kind) }
                seen.entries.sortedByDescending { it.value }.take(2000).forEach { keep += it.key }
                seen = HashMap(seen.filterKeys { it in keep })
            }
            return Snapshot(items, seen, now, total) to fresh
        }
    }
}

/** Danh sách văn bản đầy đủ đã lưu trên máy. */
data class SavedList(
    val items: List<Item>,
    /** Số văn bản eGov đếm nhưng không đọc được ở lần tải hết gần nhất (thường là 0). */
    val gap: Int,
    val fullAt: Long,
) {
    /** Lâu lâu tải lại từ đầu để bỏ văn bản đã thu hồi; lần trước còn thiếu thì tải lại sớm hơn. */
    fun isOld(now: Long = System.currentTimeMillis()) = now - fullAt > (if (gap > 0) 1 else 7) * 24 * 3_600_000L

    fun json(): JSONObject = JSONObject().put("items", items.json()).put("gap", gap).put("fullAt", fullAt)

    companion object {
        fun of(o: JSONObject) = SavedList(o.getJSONArray("items").items(), o.getInt("gap"), o.getLong("fullAt"))
    }
}

/** Gộp các trang, giữ thứ tự đọc; văn bản trùng thì lấy bản mới hơn. */
class ItemMerger(private val kind: Kind, first: List<Item> = emptyList()) {
    val items = ArrayList<Item>(first.size)
    private val index = HashMap<String, Int>()

    init { add(first) }

    fun add(more: List<Item>) {
        for (item in more) {
            val id = item.listId(kind)
            val i = index[id]
            if (i != null) items[i] = item else { index[id] = items.size; items += item }
        }
    }

    operator fun contains(item: Item) = item.listId(kind) in index
}

/** Quyết định đọc tới trang nào thì đủ: chưa có gì thì đọc hết, có danh sách cũ thì chỉ đọc phần mới. */
class ListSync(kind: Kind, base: List<Item> = emptyList(), private val gap: Int = 0) {
    private val pages = ItemMerger(kind)
    private val all = ItemMerger(kind, base)
    private val hasBase = base.isNotEmpty()
    var pageCount = 0; private set
    var total = 0; private set
    val read: List<Item> get() = pages.items

    fun add(items: List<Item>, total: Int?) {
        pages.add(items)
        if (hasBase) all.add(items)
        pageCount++
        this.total = maxOf(total ?: 0, pages.items.size)
    }

    /** Danh sách cũ cộng phần vừa đọc đã khớp tổng số của eGov thì không còn văn bản nào sót. */
    val hasEverything get() = hasBase && all.items.size + gap == total

    /** Đọc thêm tới văn bản đã xem (tối đa 3 trang) để cập nhật dấu chưa xem. */
    val isUpToDate get() = hasEverything && (pageCount >= 3 || pages.items.any { !it.unread })

    /** Danh sách cũ gộp phần mới. */
    fun updated(): List<Item> {
        // eGov xếp chưa xem trước. Thấy rõ chỗ chuyển sang đã xem thì mọi văn bản chưa xem đều đã đọc tới,
        // nên văn bản cũ còn đánh dấu chưa xem mà không thấy ở đây là đã xem trên máy khác.
        val first = read.indexOfFirst { !it.unread }
        val clear = first > 0 && read.drop(first).none { it.unread } && read[first - 1].day > 0 && read[first].day > read[first - 1].day
        val items = if (!clear) all.items else all.items.map { if (it.unread && it !in pages) it.copy(unread = false, viewed = true) else it }
        return items.newestFirst()
    }
}

enum class Filter { all, unread, urgent }

/** Kết quả lọc để hiện; tính ngoài luồng giao diện vì có thể tới hàng nghìn văn bản. */
class Shown(source: List<Item>, query: String?, field: Field, filter: Filter) {
    private val found = if (query == null) source else source.filter { it.matches(query, field) }
    private val unreadItems = found.filter { it.unread }
    private val urgentItems = found.filter { it.isUrgent }
    val all = found.size
    val unread = unreadItems.size
    val urgent = urgentItems.size
    val items = when (filter) { Filter.all -> found; Filter.unread -> unreadItems; Filter.urgent -> urgentItems }
}

/** Các lần nhắc cần có: họp gần nhất trước, giờ nhắc còn ở tương lai, tối đa 50. */
data class Reminder(val id: String, val at: Long, val item: Item) {
    companion object {
        fun plan(items: List<Item>, now: Long) = items.mapNotNull { x ->
            x.startAt?.let { Reminder(x.key(Kind.meeting), it - 30 * 60_000, x) }
        }.filter { it.at > now }.distinctBy { it.id }.sortedBy { it.at }.take(50)
    }
}

data class Run(val start: Long, val end: Long?, val result: String) {
    fun json(): JSONObject = JSONObject().put("start", start).put("end", end).put("result", result)

    companion object {
        fun of(o: JSONObject) = Run(o.getLong("start"), if (o.isNull("end")) null else o.getLong("end"), o.getString("result"))
    }
}

data class AppData(
    val lists: Map<Kind, Snapshot> = emptyMap(),
    val needsLogin: Boolean = false,
    val turn: Int = 0,
    val runs: List<Run> = emptyList(),
    /** Các lời nhắc họp đã đặt, để huỷ khi cuộc họp đổi. */
    val reminders: List<String> = emptyList(),
) {
    fun json(): JSONObject = JSONObject()
        .put("lists", JSONObject().also { o -> lists.forEach { (k, v) -> o.put(k.name, v.json()) } })
        .put("needsLogin", needsLogin).put("turn", turn)
        .put("runs", JSONArray().also { a -> runs.forEach { a.put(it.json()) } })
        .put("reminders", JSONArray(reminders))

    companion object {
        fun of(o: JSONObject): AppData {
            val lists = o.getJSONObject("lists")
            val runs = o.getJSONArray("runs")
            val reminders = o.getJSONArray("reminders")
            return AppData(Kind.entries.filter { lists.has(it.name) }.associateWith { Snapshot.of(lists.getJSONObject(it.name)) },
                o.getBoolean("needsLogin"), o.getInt("turn"), List(runs.length()) { Run.of(runs.getJSONObject(it)) },
                List(reminders.length()) { reminders.getString(it) })
        }
    }
}

/** Đã qua `minutes` phút từ `last` chưa. Âm là đồng hồ máy vừa bị chỉnh lùi. */
fun isDue(last: Long?, now: Long, minutes: Int): Boolean = last == null || now - last >= minutes * 60_000L || now < last

/**
 * Văn bản đến và đi trước (thay nhau đứng đầu), rồi lịch họp. Lịch họp lâu chưa đọc thì lên thứ hai
 * để không bị bỏ mãi khi lượt nền ngắn.
 */
fun backgroundOrder(turn: Int, meetingAt: Long?, now: Long): List<Kind> {
    val docs = if (turn % 2 == 0) listOf(Kind.docIn, Kind.docOut) else listOf(Kind.docOut, Kind.docIn)
    val stale = meetingAt == null || now - meetingAt > 12 * 3_600_000
    return if (stale) listOf(docs[0], Kind.meeting, docs[1]) else docs + Kind.meeting
}

fun formatTime(at: Long, pattern: String): String =
    java.text.SimpleDateFormat(pattern, java.util.Locale("vi", "VN")).apply { timeZone = EGov.zone }.format(at)

/** Hôm nay thì chỉ ghi giờ. */
fun shortTime(at: Long): String {
    val today = formatTime(System.currentTimeMillis(), "yyyyMMdd") == formatTime(at, "yyyyMMdd")
    return formatTime(at, if (today) "HH:mm" else "HH:mm dd/MM")
}

/** "2026-01-31" -> "Thứ Bảy, 31/01/2026" */
val String.dayTitle: String
    get() {
        val at = Item(date = this, start = "12:00").startAt ?: return this
        val names = listOf("Chủ Nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy")
        val day = GregorianCalendar(EGov.zone).apply { timeInMillis = at }.get(Calendar.DAY_OF_WEEK)
        return "${names[day - 1]}, $dayMonthYear"
    }

fun aboutLeft(ms: Long) =
    if (ms < 55_000) "còn khoảng ${ceil(ms / 10_000.0).toInt().coerceAtLeast(1) * 10} giây" else "còn khoảng ${ceil(ms / 60_000.0).toInt()} phút"
