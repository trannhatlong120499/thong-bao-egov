package com.canhan.egov

import android.webkit.WebView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

/** Chạy reader.js thật trong WebView thật, trên trang HTML bịa (không kết nối tới eGov). */
@RunWith(AndroidJUnit4::class)
class WebTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext.applicationContext
    private fun main(work: suspend () -> Unit) = runBlocking { withContext(Dispatchers.Main) { work() } }
    private fun WebView.show(html: String, url: String) = loadDataWithBaseURL(url, html, "text/html", "utf-8", url)
    private fun table(rows: String) =
        "<table><thead><tr><th>Số ký hiệu</th><th>Trích yếu</th><th>Độ mật</th><th>Ngày ban hành</th></tr></thead><tbody>$rows</tbody></table>"

    @Test fun docsWithSecretAndQuery() = main {
        val items = Reader(context).read(Kind.docOut) {
            it.show(table("""<tr><td>01/VD</td><td><a href="/document/xem-di-xem?documentId=7">Nội dung mẫu</a></td><td>Thường</td><td>01/01/2030</td></tr>
                <tr><td>02/VD</td><td>KHONG DUOC LO</td><td>Mật</td><td>01/01/2030</td></tr>"""), Kind.docOut.url)
        }
        assertEquals(listOf("01/VD", "02/VD"), items.map { it.no })
        assertEquals(EGov.BASE + "/document/xem-di-xem?documentId=7", items[0].documentUrl)
        assertTrue(items[1].secret && "KHONG" !in items[1].title)
    }

    @Test fun lateRowsAndEmptyTable() = main {
        val late = "<script>setTimeout(() => { document.querySelector('tbody').innerHTML = '<tr><td>03/VD</td><td>Tải chậm</td><td></td><td></td></tr>' }, 5000)</script>"
        val reader = Reader(context)
        assertEquals(listOf("03/VD"), reader.read(Kind.docIn) { it.show(table("") + late, Kind.docIn.url) }.map { it.no })
        // Đọc lại ngay: không được nhận nhầm trang cũ còn đang hiện.
        assertTrue(reader.read(Kind.docIn) { it.show(table(""), Kind.docIn.url) }.isEmpty())
    }

    @Test fun scheduleSwitchesToWeek() = main {
        val items = Reader(context).read(Kind.meeting) {
            it.show("""<app-schedule-user><ul><li class="nav-item" id="w"><a onclick="document.getElementById('w').classList.add('active-nav')">1 tuần</a></li></ul>
                <h5>Thứ Năm 3/1/2030</h5><ul><li class="event-list"><p>8:00 - 9:30</p><h6>Họp mẫu</h6><p>Người mẫu</p><p>Phòng mẫu</p></li></ul></app-schedule-user>""", Kind.meeting.url)
        }
        assertEquals(listOf("2030-01-03", "08:00", "09:30", "Họp mẫu", "Phòng mẫu"), items.single().run { listOf(date, start, end, title, place) })
    }

    @Test fun loginPagesAreDetected() = main {
        for (url in listOf("https://sso.example.invalid/login", EGov.BASE + "/account/login?returnUrl=x")) {
            try { Reader(context).read(Kind.docIn) { it.show(table(""), url) }; fail("phải báo hết phiên") } catch (_: ReadError.NeedLogin) {}
        }
    }

    @Test fun timeout() = main {
        try { Reader(context).read(Kind.docIn, 3000) { it.show("<p>chưa có bảng</p>", Kind.docIn.url) }; fail("phải báo quá giờ") } catch (_: ReadError.Timeout) {}
    }

    /** 265 văn bản, 208 chưa xem đứng trước, 57 đã xem dồn cuối; 10 dòng mỗi trang; số trang đổi trước khi dữ liệu về. */
    private val bigTable = """    <div class="data-table-container"><ng-select><div class="ng-select-container"><div class="ng-value">10</div><input id="pick"></div></ng-select><input name="term">
    <table><thead><tr><th>Số ký hiệu</th><th>Trích yếu</th><th>Số đi</th><th>Ngày Ban Hành</th></tr>
    <tr><th><input id="fno"></th><th><input id="ftitle"></th><th><input></th><th><input></th></tr></thead><tbody id="rows"></tbody></table>
    <div id="sum"></div><ul class="pagination"><li id="cur" class="active"></li><li id="next"><a title="Trang sau">›</a></li></ul></div><div id="panel"></div>
    <script>
    const ${'$'} = (s) => document.querySelector(s), day = (back) => { const d = new Date(2026, 11, 26 - back); return `${'$'}{d.getDate()}/${'$'}{d.getMonth() + 1}/${'$'}{d.getFullYear()}`; };
    const all = [...Array(265)].map((_, i) => i < 208 ? { no: 'CX' + i, unread: true, day: day(i + 1) } : { no: 'DX' + (i - 208), day: day(i - 208) });
    all.forEach((x, i) => { x.n = 1000 - i; x.title = 'Mẫu ' + (i % 100); });
    let page = 1, size = 10, timer;
    function draw() {
      ${'$'}('#cur').textContent = page;
      setTimeout(() => {
        const list = all.filter((x) => (x.no + x.title).includes(${'$'}('input[name=term]').value) && x.title.includes(${'$'}('#ftitle').value));
        ${'$'}('#rows').innerHTML = list.slice(page * size - size, page * size).map((x) => `<tr><td>${'$'}{x.no}</td><td><a class="${'$'}{x.unread ? 'text-unread' : ''}" href="/document/xem-di-xem?documentId=${'$'}{x.no}">${'$'}{x.title}</a></td><td>${'$'}{x.n}</td><td>${'$'}{x.day}</td></tr>`).join('');
        ${'$'}('#sum').textContent = ` Tổng số: ${'$'}{list.length} bản ghi `;
        ${'$'}('#next').classList.toggle('disabled', page * size >= list.length);
      }, 400);
    }
    const later = () => { clearTimeout(timer); page = 1; timer = setTimeout(draw, 1500); };
    ${'$'}('#next a').onclick = () => { page++; draw(); };
    document.querySelectorAll('input').forEach((i) => i.onkeyup = later);
    ${'$'}('.ng-select-container').onmousedown = () => ${'$'}('#pick').focus() || setTimeout(() => {
      ${'$'}('#panel').innerHTML = '<div class="ng-dropdown-panel">' + [10, 50, 100, 200].map((n) => `<div class="ng-option">${'$'}{n}</div>`).join('') + '</div>';
      document.querySelectorAll('.ng-option').forEach((o) => o.onclick = () => { size = +o.textContent; ${'$'}('.ng-value').textContent = size; ${'$'}('#panel').innerHTML = ''; later(); });
    }, 100);
    draw();
    </script>"""

    @Test fun wholeListIsLoadedThenSortedByDate() = main {
        val store = Store(context, "test").apply { deleteAll() }
        val list = FullList(Kind.docOut, store, Reader(context))
        list.reload { it.show(bigTable, Kind.docOut.url) }
        assertNull(list.error)
        assertTrue(list.complete && !list.busy)
        assertEquals(listOf(265, 265), listOf(list.items.size, list.total))
        assertEquals(listOf("DX0", "CX0", "DX1", "CX1"), list.items.take(4).map { it.no })
        assertEquals(208, list.items.count { it.unread })
        assertEquals("BODY", list.reader.web.run("document.activeElement.tagName"))

        list.search("Mẫu 7", Field.title)
        assertEquals(23, list.items.size)
        // Cột "Số ký hiệu" cố tình không lọc được để thử ô tìm nhanh.
        list.search("DX56", Field.number)
        assertEquals(listOf("DX56"), list.items.map { it.no })
        list.search("", Field.all)
        assertEquals(265, list.items.size)

        // Mở lại app: hiện ngay danh sách đã lưu, trang đầu của lượt kiểm tra khớp tổng số thì không cần mở eGov nữa.
        val again = FullList(Kind.docOut, store, Reader(context))
        again.restore()
        assertEquals(265, again.items.size)
        val new = Item(no = "MOI", title = "Mẫu mới", issued = "27/12/2026", unread = true)
        val first = Snapshot(listOf(new) + again.items.take(9), total = 270)
        assertFalse("còn thiếu văn bản thì phải tải tiếp", again.catchUp(first))
        assertTrue(again.catchUp(first.copy(total = 266)))
        assertEquals("MOI", again.items.first().no)
        assertNull(again.loadState)
        store.deleteAll()
    }

    @Test fun documentDetailAndFiles() = main {
        val model = DocumentModel(context, "", Demo.html)
        model.start()
        model.load()
        assertNull(model.error)
        assertEquals(listOf("Trích yếu", "Số ký hiệu", "Người ký", "Số đến"), model.detail!!.fields.map { it.first })
        assertEquals(listOf("pdf", "docx", "xlsx", "pdf"), model.detail!!.files.map { it.type })
        for (i in 0..2) {
            model.selected = i
            model.openSelected()
            val file = (model.files[i] as? FileState.Ready)?.file ?: throw AssertionError("tệp $i: ${model.files[i]}")
            assertEquals(model.detail!!.files[i].name, file.name)
            when (i) {
                0 -> PdfPages(file).run { assertEquals(3, shapes.size); assertEquals(400, draw(1, 400)!!.width); close() }
                else -> {
                    val html = Office.html(file)
                    println("EGOV-HTML $i $html")
                    assertTrue("không đọc được ${file.name}", html != null && (if (i == 1) "</p>" else "<td>") in html)
                }
            }
        }
        model.close()
        Files.clear(context)
    }

    /** Nút tải hỏng thì lấy từ trình xem PDF, và phải đúng tệp đã chọn. */
    @Test fun brokenDownloadUsesTheRightPdfFromViewer() = main {
        val item = "<div class='file-item'><button class='file-name-btn'>x.pdf</button><a class='download-icon'>t</a></div>"
        val model = DocumentModel(context, "", """
            <div class="card-body"><h5>Chi tiết văn bản</h5><table><tr><th>A:</th><td>b</td></tr><tr><th>Tệp:</th><td><div class="file-list">$item$item</div></td></tr></table></div><iframe></iframe>
            <script>
            const items = [...document.querySelectorAll('.file-item')];
            const open = (i, delay = 1200) => {
              items.forEach((x, k) => x.classList.toggle('is-active', k === i));
              setTimeout(() => {
                document.querySelector('iframe').contentWindow.PDFViewerApplication = { pdfDocument: { getData: async () => new TextEncoder().encode('%PDF-' + i) } };
              }, delay);
            };
            items.forEach((x, i) => {
              x.querySelector('button').onclick = () => open(i);
              x.querySelector('a').href = URL.createObjectURL(new Blob(['<html>loi</html>']));
              x.querySelector('a').download = 'x.pdf';
            });
            open(1, 7000);
            </script>""")
        model.start()
        model.load()
        for (i in 0..1) {
            model.selected = i
            model.openSelected()
            val file = (model.files[i] as? FileState.Ready)?.file ?: throw AssertionError("tệp $i: ${model.files[i]}")
            assertEquals("%PDF-$i", file.readText())
        }
        model.close()
    }
}
