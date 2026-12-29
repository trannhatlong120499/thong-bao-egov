package com.canhan.egov

import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test

/** Dữ liệu bịa hoàn toàn. */
class LogicTest {
    private val now = 1_900_000_000_000
    private fun doc(no: String, day: String = "", unread: Boolean = false, viewed: Boolean = false, serial: String = "") =
        Item(no = no, title = "Mẫu $no", issued = day, unread = unread, viewed = viewed, serial = serial)
    private fun meeting(date: String, start: String, title: String = "Họp mẫu") = Item(date = date, start = start, title = title, place = "Phòng mẫu")

    @Test fun firstReadIsSilentThenOnlyNewItems() {
        val (first, none) = Snapshot.merge(null, listOf(doc("1"), doc("2")), Kind.docIn, now)
        assertTrue(none.isEmpty())
        val (second, fresh) = Snapshot.merge(first, listOf(doc("3"), doc("1")), Kind.docIn, now)
        assertEquals(listOf("3"), fresh.map { it.no })
        assertTrue(second.isNew(doc("3"), Kind.docIn, now) && !second.isNew(doc("1"), Kind.docIn, now))
        assertTrue(Snapshot.merge(second, listOf(doc("2"), doc("3")), Kind.docIn, now).second.isEmpty())
    }

    @Test fun olderOrViewedDocumentsAreNotNew() {
        val (first, _) = Snapshot.merge(null, listOf(doc("3", "03/02/2030"), doc("2", "02/02/2030")), Kind.docIn, now)
        val next = listOf(doc("4", "04/02/2030 08:00"), doc("2", "02/02/2030"), doc("1", "31/01/2030"), doc("5", "05/02/2030", viewed = true))
        assertEquals(listOf("4"), Snapshot.merge(first, next, Kind.docIn, now).second.map { it.no })
    }

    @Test fun biggerPageIsSilentOnce() {
        fun docs(n: Int) = (1..n).map { doc("$it") }
        val (first, _) = Snapshot.merge(null, docs(10), Kind.docOut, now)
        val (next, none) = Snapshot.merge(first, docs(200), Kind.docOut, now)
        assertTrue(none.isEmpty())
        assertEquals(1, Snapshot.merge(next, docs(201), Kind.docOut, now).second.size)
    }

    @Test fun onlyNewPartIsLoadedNextTime() {
        val base = (1..500).map { doc("$it") }
        val sync = ListSync(Kind.docIn, base)
        sync.add(listOf(doc("moi", unread = true)) + base.take(199), 502)
        assertFalse(sync.isUpToDate)
        sync.add(listOf(doc("moi2")), 502)
        assertTrue(sync.isUpToDate && sync.updated().size == 502)
    }

    @Test fun documentViewedElsewhereLosesUnreadMark() {
        val base = listOf(doc("a", "01/01/2030", unread = true), doc("b", "05/01/2030"), doc("c", "03/01/2030", unread = true))
        val sync = ListSync(Kind.docIn, base)
        sync.add(listOf(base[2], base[1]), 3)
        assertEquals(listOf("c"), sync.updated().filter { it.unread }.map { it.no })
    }

    @Test fun newestFirst() {
        val list = listOf(doc("cu", "01/01/2030"), doc("khong"), doc("moi", "20/02/2030 08:05"), doc("so9", "01/02/2030", serial = "9"), doc("so10", "01/02/2030", serial = "10"))
        assertEquals(listOf("moi", "so10", "so9", "cu", "khong"), list.newestFirst().map { it.no })
        assertEquals(203002200805, list[2].sortKey)
    }

    @Test fun tenThousandDocumentsStayFast() {
        val items = (0 until 10_000).map { doc("$it/VD", "%02d/%02d/2029".format(it % 28 + 1, it % 12 + 1), unread = it < 300) }
        val begin = System.nanoTime()
        val sorted = ItemMerger(Kind.docIn, items).items.newestFirst()
        assertEquals(1, Shown(sorted, "9999/vd", Field.all, Filter.all).all)
        val ms = (System.nanoTime() - begin) / 1_000_000
        println("10000 văn bản: $ms ms")
        assertTrue("$ms ms", ms < 3000)
    }

    @Test fun searchIgnoresAccents() {
        val x = Item(no = "12/QĐ-VD", title = "Quyết định về Đường sá", serial = "345")
        assertTrue(x.matches("quyet dinh duong") && x.matches("12/qd", Field.number) && x.matches("345", Field.serial) && x.matches(" "))
        assertFalse(x.matches("345", Field.title))
    }

    @Test fun meetingTimesUseVietnamTime() {
        val at = meeting("2030-01-03", "08:00").startAt!!
        assertEquals("2030-01-03T01:00:00Z", java.time.Instant.ofEpochMilli(at).toString())
        val x = meeting("2030-01-03", "08:00").copy(end = "09:30")
        assertEquals("Còn 45 phút", x.timeLeft(at - 45 * 60_000))
        assertEquals("Còn 2 giờ 5 phút", x.timeLeft(at - 125 * 60_000))
        assertEquals("Đang diễn ra", x.timeLeft(at + 80 * 60_000))
        assertNull(x.timeLeft(at + 91 * 60_000))
        assertEquals("Thứ Năm, 03/01/2030", "2030-01-03".dayTitle)
    }

    @Test fun reminderPlan() {
        val at = meeting("2030-01-03", "08:00").startAt!!
        val plan = Reminder.plan(listOf(meeting("2030-01-03", "09:00"), meeting("2030-01-03", "08:00"), meeting("2030-01-03", "08:00"), meeting("2030-01-02", "08:00"), meeting("", "")), at - 3_600_000)
        assertEquals(listOf("08:00", "09:00"), plan.map { it.item.start })
        assertEquals(at - 30 * 60_000, plan[0].at)
        assertEquals(50, Reminder.plan((1..80).map { meeting("2030-02-01", "08:00", "Họp $it") }, at).size)
    }

    @Test fun notificationTexts() {
        assertEquals("Văn bản đến: 1" to "Mẫu 1", Notifier.texts(Kind.docIn, listOf(doc("1")))[0])
        assertFalse(Notifier.texts(Kind.docIn, listOf(Item(no = "2", title = "KHONG DUOC LO", secret = true)))[0].second.contains("LO"))
        assertEquals(1, Notifier.texts(Kind.docOut, (1..5).map { doc("$it") }).size)
    }

    @Test fun backgroundRules() {
        assertEquals(listOf(Kind.docIn, Kind.docOut, Kind.meeting), backgroundOrder(0, now, now))
        assertEquals(listOf(Kind.docOut, Kind.meeting, Kind.docIn), backgroundOrder(1, null, now))
        assertFalse(isDue(now, now + 9 * 60_000, 10))
        assertTrue(isDue(now, now + 10 * 60_000, 10) && isDue(null, now, 10) && isDue(now, now - 1, 10))
    }

    @Test fun savedDataRoundTrip() {
        val (snapshot, _) = Snapshot.merge(null, listOf(doc("1", "01/01/2030", unread = true)), Kind.docIn, now, 7)
        val data = AppData(mapOf(Kind.docIn to snapshot), true, 1, listOf(Run(1, null, "a"), Run(2, 3, "b")), listOf("x"))
        assertEquals(data, AppData.of(JSONObject(data.json().toString())))
        val list = SavedList(snapshot.items, 2, now)
        assertEquals(list, SavedList.of(JSONObject(list.json().toString())))
    }

    @Test fun fileNamesAndErrorPages() {
        assertEquals("a-b.pdf", Files.fileName("2030/01/a-b.PDF", "pdf"))
        assertTrue(Files.fileName("ế".repeat(300), "docx").toByteArray().size <= 205)
        assertEquals("pdf", Files.realType("%PDF-1.7".toByteArray(), ""))
        assertThrows(FileError::class.java) { Files.realType("<html>loi</html>".toByteArray(), "docx") }
    }
}
