// Hai hàm này chạy BÊN TRONG trang eGov và chỉ đọc nội dung đang hiển thị.
// Không đọc cookie, mã xác thực hay mật khẩu; không mở hoặc xử lý văn bản.
// Mỗi hàm phải tự chứa đủ mọi thứ vì Chrome chép nguyên hàm sang trang.

function readDocs(path) {
  if (location.pathname !== path) return { ready: false };
  const txt = (e) => (e ? e.textContent.replace(/\s+/g, ' ').trim() : '');
  const norm = (s) => s.normalize('NFC').toLowerCase();
  for (const table of document.querySelectorAll('table')) {
    const head = table.tHead && table.tHead.rows[0];
    if (!head) continue;
    const cols = [...head.cells].map((c) => norm(txt(c)));
    const iTitle = cols.indexOf('trích yếu');
    const iNo = cols.indexOf('số ký hiệu');
    if (iTitle < 0 || iNo < 0) continue;
    const at = (row, name) => {
      const i = cols.indexOf(name);
      return i < 0 ? '' : txt(row.cells[i]);
    };
    // Địa chỉ trang chi tiết có sẵn trong ô trích yếu; chỉ đọc, không bấm.
    const linkOf = (cell) => {
      const a = cell && cell.querySelector('a[href]');
      if (!a) return '';
      const u = new URL(a.getAttribute('href'), location.origin);
      return u.origin === location.origin && u.pathname.startsWith('/document/') ? u.pathname + u.search : '';
    };
    const items = [];
    for (const body of table.tBodies) {
      for (const row of body.rows) {
        if (!txt(row.cells[iTitle]) && !txt(row.cells[iNo])) continue;
        if (row.cells.length <= Math.max(iTitle, iNo)) continue;
        const secrecy = norm(at(row, 'độ mật'));
        const secret = secrecy !== '' && secrecy !== 'thường';
        items.push({
          no: at(row, 'số ký hiệu'),
          title: secret ? '(Văn bản có độ mật, mở eGov để xem)' : at(row, 'trích yếu'),
          secret,
          issued: at(row, 'ngày ban hành'),
          received: at(row, 'ngày nhận'),
          urgency: at(row, 'cấp độ'),
          from: at(row, 'cơ quan ban hành'),
          kind: at(row, 'loại văn bản'),
          signer: at(row, 'người ký'),
          link: linkOf(row.cells[iTitle]),
        });
      }
    }
    return { ready: true, items };
  }
  return { ready: false };
}

function readSchedule(path) {
  if (location.pathname !== path) return { ready: false };
  const root = document.querySelector('app-schedule-user');
  if (!root) return { ready: false };
  const txt = (e) => (e ? e.textContent.replace(/\s+/g, ' ').trim() : '');
  const week = [...root.querySelectorAll('li.nav-item')].find((li) => /1 tuần/i.test(txt(li).normalize('NFC')));
  if (week && !week.classList.contains('active-nav')) {
    week.querySelector('a').click();
    return { ready: false };
  }
  let date = '';
  const items = [];
  for (const el of root.querySelectorAll('h5, li.event-list')) {
    if (el.tagName === 'H5') {
      const m = txt(el).match(/(\d{1,2})\/(\d{1,2})\/(\d{4})/);
      if (m) date = `${m[3]}-${m[2].padStart(2, '0')}-${m[1].padStart(2, '0')}`;
      continue;
    }
    const ps = [...el.querySelectorAll('p')].map(txt);
    const time = (ps[0] || '').match(/(\d{1,2}:\d{2})\s*-\s*(\d{1,2}:\d{2})/) || [];
    const rest = ps.slice(1).filter(Boolean);
    items.push({
      date,
      start: (time[1] || '').padStart(5, '0'),
      end: (time[2] || '').padStart(5, '0'),
      title: txt(el.querySelector('h6')),
      host: txt(el.querySelector('p .text-body')),
      place: rest.length ? rest[rest.length - 1] : '',
      people: rest.slice(0, -1).join('; '),
    });
  }
  return { ready: true, items };
}

// ---------- Xem toàn bộ danh sách: chỉ lật trang và tìm kiếm, không đụng tới văn bản ----------

function docTable() {
  const norm = (e) => e.textContent.replace(/\s+/g, ' ').trim().normalize('NFC').toLowerCase();
  return [...document.querySelectorAll('.data-table-container')].find((box) => {
    const head = box.querySelector('table') && box.querySelector('table').tHead;
    return head && head.rows[0] && [...head.rows[0].cells].some((c) => norm(c) === 'trích yếu');
  });
}

function nextLink(box) {
  const a = box.querySelector('.pagination a[title="Trang sau"]');
  return a && !a.closest('li').classList.contains('disabled') ? a : null;
}

function readPage(path) {
  const r = readDocs(path);
  const box = r.ready && docTable();
  if (!box || box.querySelector('.table-loading-overlay')) return { ready: false };
  const active = box.querySelector('.pagination li.active');
  const total = box.textContent.normalize('NFC').match(/Tổng số:\s*([\d.,]+)/);
  return {
    ready: true,
    items: r.items,
    page: active ? parseInt(active.textContent, 10) || 1 : 1,
    hasNext: !!nextLink(box),
    total: total ? parseInt(total[1].replace(/\D/g, ''), 10) : r.items.length,
  };
}

function goNextPage(path) {
  const box = location.pathname === path && docTable();
  const a = box && nextLink(box);
  if (a) a.click();
  return !!a;
}

function searchDocs(path, term) {
  const box = location.pathname === path && docTable();
  const input = box && box.querySelector('input[name="term"]');
  if (!input) return false;
  input.value = term;
  input.dispatchEvent(new Event('input', { bubbles: true }));
  input.dispatchEvent(new KeyboardEvent('keyup', { bubbles: true }));
  return true;
}
