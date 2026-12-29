// Hai hàm này chạy BÊN TRONG trang eGov và chỉ đọc nội dung đang hiển thị.
// Không đọc cookie, mã xác thực hay mật khẩu; không mở hoặc xử lý văn bản.

function readDocs(path) {
  if (location.pathname !== path) return { ready: false };
  const box = docTable();
  if (box && box.querySelector('.table-loading-overlay')) return { ready: false };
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
          serial: at(row, 'số đi') || at(row, 'số đến'),
          // eGov in đậm (văn bản đến) hoặc tô đỏ (văn bản đi) trích yếu của văn bản chưa xem.
          viewed: norm(at(row, 'trạng thái')).includes('đã xem'),
          unread: norm(at(row, 'trạng thái')).includes('chưa xem') || !!row.cells[iTitle].querySelector('a.fw-bold, a.text-unread'),
        });
      }
    }
    // Văn bản đi không có cột trạng thái: khi trong bảng có dòng tô đỏ thì các dòng còn lại là đã xem.
    if (path.includes('xem-di') && items.some((x) => x.unread)) for (const x of items) x.viewed = !x.unread;
    return { ready: true, items, total: totalOf(box) };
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

function totalOf(box) {
  const m = box && box.textContent.normalize('NFC').match(/Tổng số:\s*([\d.,]+)/);
  return m ? parseInt(m[1].replace(/\D/g, ''), 10) : null;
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
  return {
    ready: true,
    items: r.items,
    page: active ? parseInt(active.textContent, 10) || 1 : 1,
    hasNext: !!nextLink(box),
    total: r.total ?? r.items.length,
  };
}

// Chỉ bấm khi đang ở đúng trang `after`, để gọi lại sau khi quá giờ không nhảy cóc trang.
function goNextPage(path, after) {
  const box = location.pathname === path && docTable();
  const active = box && box.querySelector('.pagination li.active');
  const a = active && parseInt(active.textContent, 10) === after && nextLink(box);
  if (a) a.click();
  return !!a;
}

function headCells(box) {
  const norm = (e) => e.textContent.replace(/\s+/g, ' ').trim().normalize('NFC').toLowerCase();
  return [...box.querySelector('table').tHead.rows[0].cells].map((cell) => ({ cell, name: norm(cell) }));
}

// Tìm trong một cột (nếu bảng có cột đó) hoặc bằng ô tìm nhanh. Trả về cách đã dùng.
function searchDocs(path, term, column) {
  const box = location.pathname === path && docTable();
  const quick = box && box.querySelector('input[name="term"]');
  if (!quick) return '';
  const set = (input, value) => {
    if (input.value === value) return;
    input.value = value;
    input.dispatchEvent(new Event('input', { bubbles: true }));
    input.dispatchEvent(new KeyboardEvent('keyup', { bubbles: true }));
  };
  const filters = box.querySelector('table').tHead.rows[1];
  const at = headCells(box).findIndex((h) => h.name === column);
  const target = filters && at >= 0 && filters.cells[at] ? filters.cells[at].querySelector('input') : null;
  if (filters) for (const input of filters.querySelectorAll('input')) set(input, input === target ? term : '');
  set(quick, target ? '' : term);
  return target ? 'column' : 'quick';
}

// Chọn số dòng mỗi trang lớn nhất như người dùng bấm. Mỗi lần gọi làm một bước:
// 'wait' là gọi lại, 'done' là vừa chọn xong, 'same' là đã lớn nhất hoặc không có ô chọn.
function growPage(path) {
  const box = location.pathname === path && docTable();
  const select = box && box.querySelector('ng-select');
  const target = select && select.querySelector('.ng-select-container');
  if (!target) return 'same';
  const num = (e) => (e ? parseInt(e.textContent.replace(/\D+/g, ' ').trim(), 10) || 0 : 0);
  const press = () => target.dispatchEvent(new MouseEvent('mousedown', { bubbles: true, cancelable: true }));
  const options = [...document.querySelectorAll('.ng-dropdown-panel .ng-option')].sort((a, b) => num(b) - num(a));
  if (!options.length) { press(); return 'wait'; }
  if (num(options[0]) <= num(select.querySelector('.ng-value'))) { options[0].click(); return 'same'; }
  options[0].click();
  return 'done';
}

// ---------- Trang chi tiết: đọc bảng thông tin, danh sách tệp và tải tệp người dùng chọn ----------

function readDetail() {
  const txt = (e) => (e ? e.textContent.replace(/\s+/g, ' ').trim() : '');
  const title = [...document.querySelectorAll('h5')].find((h) => /^chi tiết văn bản$/i.test(txt(h).normalize('NFC')));
  const card = title && title.closest('.card-body');
  const table = card && card.querySelector('table');
  if (!table) return { ready: false };
  const fields = [];
  for (const row of table.rows) {
    const th = row.querySelector('th'), td = row.querySelector('td');
    if (!th || !td || td.querySelector('.file-list')) continue;
    const value = txt(td);
    if (value) fields.push({ name: txt(th).replace(/\s*:$/, ''), value });
  }
  const files = [...table.querySelectorAll('.file-list .file-item')].map((item) => {
    const button = item.querySelector('.file-name-btn');
    const full = (button && button.title) || '';
    const kind = decodeURIComponent(full).match(/\.([a-z0-9]{2,5})(?=[?#&]|$)/i) || txt(button).match(/\.([a-z0-9]{2,5})$/i);
    return { name: txt(button), type: kind ? kind[1].toLowerCase() : '' };
  });
  return { ready: fields.length > 0, fields, files };
}

// Bấm nút "Tải tệp" của đúng tệp người dùng chọn. Không đọc địa chỉ tệp.
function downloadFile(index) {
  const list = document.querySelector('.file-list');
  const item = list && list.querySelectorAll('.file-item')[index];
  const link = item && item.querySelector('a.download-icon[href]');
  if (link) link.click();
  return !!link;
}
