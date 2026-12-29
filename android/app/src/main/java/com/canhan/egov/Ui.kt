@file:OptIn(ExperimentalMaterial3Api::class)

package com.canhan.egov

import android.webkit.WebView
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.graphics.vector.rememberVectorPainter
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private val Orange = Color(0xFFE8730C)
private val Red = Color(0xFFE5392F)
private val Green = Color(0xFF2FA84F)

@Composable
fun AppTheme(content: @Composable () -> Unit) {
    val colors = if (isSystemInDarkTheme()) darkColorScheme(
        primary = Color(0xFF4DA3FF), onPrimary = Color.White, background = Color.Black, surface = Color.Black,
        surfaceContainer = Color(0xFF16171A), surfaceContainerLow = Color(0xFF16171A), surfaceContainerHigh = Color(0xFF1F2024), surfaceContainerHighest = Color(0xFF26272C),
        secondaryContainer = Color(0xFF17324F), onSecondaryContainer = Color(0xFF9CCBFF), onSurfaceVariant = Color(0xFFA0A3AA), outlineVariant = Color(0xFF2E3036),
    ) else lightColorScheme(
        primary = Color(0xFF0A73E8), onPrimary = Color.White, background = Color.White, surface = Color.White,
        surfaceContainer = Color(0xFFF6F7F9), surfaceContainerLow = Color(0xFFF6F7F9), surfaceContainerHigh = Color(0xFFF0F1F5), surfaceContainerHighest = Color(0xFFE9EBF0),
        secondaryContainer = Color(0xFFDCEBFD), onSecondaryContainer = Color(0xFF0A5DBD), onSurfaceVariant = Color(0xFF74777F), outlineVariant = Color(0xFFE3E5EA),
    )
    MaterialTheme(colors, content = content)
}

@Composable
fun Kind.icon(): Painter = when (this) {
    Kind.docIn -> painterResource(R.drawable.ic_inbox)
    Kind.docOut -> rememberVectorPainter(Icons.AutoMirrored.Filled.Send)
    Kind.meeting -> rememberVectorPainter(Icons.Filled.DateRange)
}

/** Văn bản đang mở để đọc. */
data class DocumentPage(val item: Item, val kind: Kind)

@Composable
fun App() = AppTheme {
    var page by remember { mutableStateOf(Demo.page()) }
    var status by rememberSaveable { mutableStateOf(Demo.status) }
    val wanted = when {
        Model.showLogin || Model.askLogin || page != null || status -> null
        Model.checking != null -> LoadState("Đang cập nhật từ eGov")
        else -> Model.lists[Model.tab]?.loadState
    }
    var overlay by remember { mutableStateOf<LoadState?>(null) }
    var hidden by remember { mutableStateOf(false) }
    val focus = LocalFocusManager.current
    LaunchedEffect(wanted) {
        if (wanted != null) {
            if (hidden) return@LaunchedEffect
            if (overlay == null) focus.clearFocus()
            overlay = wanted
        } else {
            // Giữ thêm một nhịp để không nháy giữa hai bước.
            if (page == null && !status) delay(500)
            hidden = false
            overlay = null
        }
    }
    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        Box(Modifier.fillMaxSize()) {
            Box(Modifier.fillMaxSize().then(if (overlay != null) Modifier.blur(14.dp) else Modifier)) {
                Main({ page = it }, { status = true })
            }
            overlay?.let { state -> LoadingOverlay(state) { hidden = true; overlay = null } }
            AnimatedVisibility(status, enter = fadeIn(), exit = fadeOut()) { StatusScreen { status = false } }
            page?.let { now -> key(now) { DocumentScreen(now) { page = null } } }
            if (Model.showLogin) LoginScreen()
        }
    }
    if (Model.askLogin) AlertDialog(
        onDismissRequest = { Model.askLogin = false },
        title = { Text("Phiên đăng nhập đã hết") },
        text = { Text("Đăng nhập lại eGov để tiếp tục cập nhật. Dữ liệu cũ vẫn được giữ.") },
        confirmButton = { TextButton({ Model.openLogin() }) { Text("Đăng nhập") } },
        dismissButton = { TextButton({ Model.askLogin = false }) { Text("Để sau") } },
    )
}

@Composable
private fun Main(open: (DocumentPage) -> Unit, showStatus: () -> Unit) {
    Scaffold(
        containerColor = MaterialTheme.colorScheme.background,
        bottomBar = {
            NavigationBar {
                for (kind in Kind.entries) NavigationBarItem(
                    selected = Model.tab == kind, onClick = { Model.tab = kind },
                    icon = { Icon(kind.icon(), null) }, label = { Text(kind.label) },
                    colors = NavigationBarItemDefaults.colors(selectedIconColor = MaterialTheme.colorScheme.primary, selectedTextColor = MaterialTheme.colorScheme.primary))
            }
        },
    ) { inset ->
        val tab = Model.tab
        // Mỗi tab giữ riêng chỗ đang cuộn và chữ đang tìm.
        val holder = androidx.compose.runtime.saveable.rememberSaveableStateHolder()
        Box(Modifier.padding(inset).consumeWindowInsets(inset)) {
            holder.SaveableStateProvider(tab) {
                if (tab == Kind.meeting) MeetingsScreen(showStatus) else DocumentsScreen(Model.lists.getValue(tab), open, showStatus)
            }
        }
    }
}

@Composable
private fun Header(title: String, busy: Boolean, refresh: () -> Unit, showStatus: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(start = 16.dp, end = 4.dp, top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, Modifier.weight(1f), fontSize = 28.sp, fontWeight = FontWeight.Bold)
        IconButton(refresh, enabled = !busy && Model.checking == null) { Icon(Icons.Filled.Refresh, "Kiểm tra ngay") }
        IconButton(showStatus) { Icon(Icons.Filled.Settings, "Trạng thái") }
    }
}

@Composable
private fun SearchBox(text: String, hint: String, change: (String) -> Unit, search: () -> Unit = {}) {
    val focus = LocalFocusManager.current
    TextField(
        text, change, Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 6.dp), singleLine = true,
        placeholder = { Text(hint, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        leadingIcon = { Icon(Icons.Filled.Search, null) },
        trailingIcon = if (text.isEmpty()) null else ({ IconButton({ change("") }) { Icon(Icons.Filled.Close, "Xoá chữ") } }),
        shape = RoundedCornerShape(14.dp),
        colors = TextFieldDefaults.colors(focusedIndicatorColor = Color.Transparent, unfocusedIndicatorColor = Color.Transparent,
            focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh, unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { focus.clearFocus(); search() }),
    )
}

@Composable
private fun Chip(text: String, on: Boolean, click: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Text(text, Modifier.clip(CircleShape).background(if (on) colors.primary else colors.surfaceContainerHigh).clickable(onClick = click)
        .padding(horizontal = 14.dp, vertical = 8.dp).semantics { stateDescription = if (on) "Đang chọn" else "" },
        color = if (on) colors.onPrimary else colors.onSurface, fontSize = 14.sp, fontWeight = if (on) FontWeight.SemiBold else FontWeight.Normal, maxLines = 1)
}

@Composable
private fun Badge(text: String, color: Color) =
    Text(text, Modifier.background(color.copy(alpha = 0.14f), CircleShape).padding(horizontal = 7.dp, vertical = 1.dp), color = color, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1)

@Composable
private fun Small(text: String, modifier: Modifier = Modifier, lines: Int = Int.MAX_VALUE) =
    Text(text, modifier, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, lineHeight = 17.sp, maxLines = lines, overflow = TextOverflow.Ellipsis)

@Composable
private fun Problem(text: String) = Row(Modifier.padding(horizontal = 16.dp, vertical = 6.dp)) {
    Icon(Icons.Filled.Warning, null, Modifier.size(18.dp), tint = Orange)
    Text(text, Modifier.padding(start = 8.dp), color = Orange, fontSize = 13.sp, lineHeight = 17.sp)
}

/** Chỉ hiện khi có việc cần người dùng để ý: phải đăng nhập lại hoặc đọc bị lỗi. */
@Composable
private fun Notice(kind: Kind, listError: Boolean = false) {
    if (Model.data.needsLogin) TextButton({ Model.openLogin() }, Modifier.padding(horizontal = 8.dp)) {
        Icon(Icons.Filled.Person, null, tint = Red)
        Text("Phiên đã hết. Chạm để đăng nhập lại", Modifier.padding(start = 8.dp), color = Red)
    }
    (Model.errors[kind].takeIf { !listError } ?: Model.storageError)?.let { Problem(it) }
}

@Composable
private fun StatusLine(kind: Kind, busy: String?, count: String) = Row(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
    if (busy != null) CircularProgressIndicator(Modifier.padding(end = 8.dp).size(14.dp), strokeWidth = 2.dp)
    Small(busy ?: listOf(count, Model.data.lists[kind]?.let { "Cập nhật ${shortTime(it.updatedAt)}" } ?: "Chưa cập nhật").filter { it.isNotEmpty() }.joinToString(" · "))
}

/** Tab Văn bản đến / Văn bản đi: mặc định là toàn bộ văn bản, đã xem lẫn chưa xem, mới nhất trước. */
@Composable
private fun DocumentsScreen(list: FullList, open: (DocumentPage) -> Unit, showStatus: () -> Unit) {
    val kind = list.kind
    val snapshot = Model.data.lists[kind]
    var query by rememberSaveable { mutableStateOf("") }
    var field by rememberSaveable { mutableStateOf(Field.all) }
    var filter by rememberSaveable { mutableStateOf(Demo.filter) }
    var shown by remember { mutableStateOf<Shown?>(null) }
    val scope = Model.scope
    // Chữ đang gõ chưa bấm Tìm: lọc trong phần đã tải.
    val typing = query.isNotBlank() && (query.trim() != list.term || field != list.field)
    // Có đủ danh sách thì lọc ngay trên máy. Riêng số đến không có trong bảng của eGov nên cần nhờ eGov tìm.
    val canSearchServer = !list.complete || kind == Kind.docIn

    LaunchedEffect(Model.lastCheck) {
        if (Model.demo) return@LaunchedEffect
        list.restore()
        // Tách khỏi màn hình: chuyển tab giữa chừng thì vẫn làm tiếp.
        if (Model.lastCheck != null) scope.launch { list.checked(Model.data.lists[kind]) }
    }
    val source = list.items
    val fromSnapshot = list.isEmpty && list.term.isEmpty()
    LaunchedEffect(source, fromSnapshot, snapshot, query, field, filter, list.term) {
        if (typing) delay(150)
        // Trong lúc đợi eGov thì hiện ngay các văn bản đã lưu.
        val from = if (fromSnapshot) snapshot?.items.orEmpty() else source
        val text = query.takeIf { typing }
        shown = withContext(Dispatchers.Default) { Shown(if (fromSnapshot) from.newestFirst() else from, text, field, filter) }
    }
    val refresh: () -> Unit = { scope.launch { Model.checkAll(); if (!Model.data.needsLogin) list.reload() } }
    val search = { if (canSearchServer && typing) scope.launch { list.search(query, field) } }

    Column(Modifier.fillMaxSize()) {
        Header(kind.label, list.busy, refresh, showStatus)
        SearchBox(query, "Trích yếu, ${Field.serial.label(kind).lowercase()}, số ký hiệu", {
            query = it
            if (it.isEmpty() && list.term.isNotEmpty()) scope.launch { list.search("", field) }
        }, { search() })
        if (query.isNotEmpty()) Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 4.dp), Arrangement.spacedBy(8.dp)) {
            for (value in Field.entries) Chip(value.label(kind), field == value) { field = value }
        }
        PullToRefreshBox(false, refresh, Modifier.fillMaxSize()) {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 16.dp)) {
                item {
                    Notice(kind, list.error != null)
                    Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 6.dp), Arrangement.spacedBy(8.dp)) {
                        Chip("Tất cả ${(shown?.all ?: 0).grouped}", filter == Filter.all) { filter = Filter.all }
                        Chip("Chưa xem ${(shown?.unread ?: 0).grouped}", filter == Filter.unread) { filter = Filter.unread }
                        // Văn bản đi trên eGov không có cột cấp độ.
                        if ((shown?.urgent ?: 0) > 0 || filter == Filter.urgent) Chip("Khẩn ${(shown?.urgent ?: 0).grouped}", filter == Filter.urgent) { filter = Filter.urgent }
                    }
                    if (list.loadingAll) LoadingBar(list.loaded, list.total, list.remaining)
                    else StatusLine(kind, if (!list.busy) null else if (list.term.isEmpty()) "Đang xem có gì mới…" else "Đang tìm trên eGov…",
                        if (list.term.isEmpty()) "" else "Kết quả tìm “${list.term}” trên eGov")
                    if (typing && canSearchServer) TextButton({ search() }, Modifier.padding(horizontal = 8.dp)) {
                        Icon(Icons.Filled.Search, null); Text("Tìm “$query” trên eGov", Modifier.padding(start = 8.dp), maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    val error = list.error
                    if (error != null) {
                        Problem(error)
                        Row(Modifier.padding(horizontal = 8.dp)) {
                            if (list.needsLogin) TextButton({ Model.openLogin() }) { Text("Đăng nhập eGov") }
                            TextButton({ scope.launch { list.reload() } }) { Text("Thử lại") }
                        }
                    } else if (shown?.items?.isEmpty() == true && !list.busy) Text(
                        when {
                            shown?.all != 0 -> if (filter == Filter.unread) "Đã xem hết." else "Không có văn bản khẩn."
                            typing -> "Không thấy văn bản nào khớp."
                            list.isEmpty && list.term.isEmpty() -> if (Model.checking != null) "Kiểm tra xong sẽ tải toàn bộ văn bản." else "Chưa có dữ liệu. Đăng nhập eGov rồi kiểm tra."
                            else -> "Không có văn bản nào."
                        }, Modifier.padding(16.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                items(shown?.items.orEmpty()) { item -> DocRow(item, kind, snapshot?.isNew(item, kind) == true) { open(DocumentPage(item, kind)) } }
            }
        }
    }
}

/** Một văn bản: chưa xem thì chấm xanh và in đậm. */
@Composable
private fun DocRow(item: Item, kind: Kind, isNew: Boolean, click: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.clickable(onClick = click).semantics(mergeDescendants = true) { stateDescription = if (item.unread) "Chưa xem" else "" }) {
        Row(Modifier.padding(start = 10.dp, end = 12.dp, top = 9.dp, bottom = 9.dp)) {
            Box(Modifier.padding(top = 5.dp).size(8.dp).background(if (item.unread) colors.primary else Color.Transparent, CircleShape))
            Column(Modifier.padding(start = 8.dp).weight(1f), Arrangement.spacedBy(2.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                  Row(Modifier.weight(1f).padding(end = 8.dp), Arrangement.spacedBy(6.dp), Alignment.CenterVertically) {
                    Text(item.no.ifEmpty { "Chưa có số" }, Modifier.weight(1f, fill = false), color = colors.primary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (isNew) Badge("Mới", Red)
                    if (item.isUrgent) Badge(item.urgency, Orange)
                    if (item.secret) Icon(Icons.Filled.Lock, "Mật", Modifier.size(14.dp), tint = Red)
                  }
                    Text(item.shownDay, color = colors.onSurfaceVariant, fontSize = 12.sp, maxLines = 1)
                }
                Text(item.title, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = if (item.unread) FontWeight.SemiBold else FontWeight.Normal, maxLines = 3, overflow = TextOverflow.Ellipsis)
                val details = listOf(if (item.serial.isEmpty()) "" else "${Field.serial.label(kind)} ${item.serial}", item.from, item.kind, item.signer).filter { it.isNotEmpty() }.joinToString(" · ")
                if (details.isNotEmpty()) Text(details, color = colors.onSurfaceVariant, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        HorizontalDivider(Modifier.padding(start = 26.dp), color = colors.outlineVariant)
    }
}

@Composable
private fun MeetingsScreen(showStatus: () -> Unit) {
    val snapshot = Model.data.lists[Kind.meeting]
    var query by rememberSaveable { mutableStateOf("") }
    // Mỗi phút tính lại cuộc họp sắp tới và thời gian còn lại.
    val now by produceState(System.currentTimeMillis()) { while (true) { delay(60_000 - System.currentTimeMillis() % 60_000); value = System.currentTimeMillis() } }
    val found = remember(snapshot, query) { snapshot?.items.orEmpty().filter { it.matches(query) } }
    val next = found.filter { it.timeLeft(now) != null }.minByOrNull { it.startAt ?: Long.MAX_VALUE }
    val days = remember(found) { found.groupBy { it.date }.toSortedMap() }
    val refresh: () -> Unit = { Model.scope.launch { Model.checkAll() } }
    Column(Modifier.fillMaxSize()) {
        Header(Kind.meeting.label, false, refresh, showStatus)
        SearchBox(query, "Tìm kiếm", { query = it })
        PullToRefreshBox(false, refresh, Modifier.fillMaxSize()) {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = 16.dp)) {
                item {
                    Notice(Kind.meeting)
                    StatusLine(Kind.meeting, null, if (found.isEmpty()) "" else "${found.size} cuộc họp")
                    if (found.isEmpty()) Text(if (snapshot == null) "Chưa có dữ liệu. Đăng nhập eGov rồi kiểm tra." else if (query.isEmpty()) "Danh sách trống." else "Không tìm thấy mục nào.",
                        Modifier.padding(16.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                for ((day, meetings) in days) {
                    item { Text(if (day.isEmpty()) "Chưa rõ ngày" else day.dayTitle, Modifier.padding(start = 16.dp, top = 14.dp, bottom = 6.dp), fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant) }
                    itemsIndexed(meetings.sortedBy { it.start }) { _, item -> MeetingRow(item, snapshot?.isNew(item, Kind.meeting) == true, item == next, now) }
                }
            }
        }
    }
}

@Composable
private fun MeetingRow(item: Item, isNew: Boolean, isNext: Boolean, now: Long) {
    val colors = MaterialTheme.colorScheme
    val left = item.timeLeft(now)
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp).alpha(if (item.startAt != null && left == null) 0.5f else 1f)
        .background(if (isNext) colors.secondaryContainer else colors.surfaceContainer, RoundedCornerShape(14.dp)).padding(12.dp), Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(if (item.end.isEmpty()) item.start else "${item.start} – ${item.end}", Modifier.weight(1f), fontSize = 16.sp, fontWeight = FontWeight.Bold, color = if (isNext) colors.primary else colors.onSurface)
            if (isNew) Badge("Mới", Red)
            if (isNext && left != null) Badge(left, colors.primary)
        }
        Text(item.title, fontSize = 15.sp, lineHeight = 20.sp, fontWeight = if (isNext) FontWeight.SemiBold else FontWeight.Normal)
        for ((icon, text) in listOf(Icons.Filled.Place to item.place, Icons.Filled.Person to item.host, Icons.Filled.AccountCircle to item.people)) if (text.isNotEmpty()) Row {
            Icon(icon, null, Modifier.size(16.dp), tint = colors.onSurfaceVariant)
            Small(text, Modifier.padding(start = 6.dp))
        }
    }
}

// Khung tải

/** Phủ mờ cả màn hình và chặn thao tác trong lúc cập nhật. */
@Composable
private fun LoadingOverlay(state: LoadState, hide: () -> Unit) {
    // Tải lâu thì mới cho ẩn khung, để không bị kẹt khi eGov chậm.
    var canHide by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { delay(30_000); canHide = true }
    Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)).clickable(remember { MutableInteractionSource() }, null) {}, Alignment.Center) {
        Surface(Modifier.padding(24.dp).widthIn(max = 340.dp), RoundedCornerShape(28.dp), shadowElevation = 16.dp) {
            Column(Modifier.padding(26.dp), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally) {
                LoadingRing(if (state.total > 0) state.loaded.toFloat() / state.total else null, (Model.checking ?: Model.tab).icon())
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(state.title, fontSize = 19.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                    if (state.total > 0) {
                        Text("${state.loaded.grouped} / ${state.total.grouped} văn bản", fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                        Small(state.remaining?.let(::aboutLeft) ?: "đang ước tính thời gian…")
                    } else Small("Vui lòng đợi một chút")
                }
                Steps()
                if (state.firstTime) Text("Chỉ lần đầu mới phải tải hết, lần sau app chỉ tải phần mới. Hãy giữ app mở tới khi xong.",
                    color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, lineHeight = 17.sp, textAlign = TextAlign.Center)
                if (canHide) OutlinedButton(hide) { Text("Xem trong lúc tải") }
            }
        }
    }
}

/** Ba danh sách app lần lượt kiểm tra. */
@Composable
private fun Steps() = Row(Modifier.fillMaxWidth()) {
    val colors = MaterialTheme.colorScheme
    val current = Model.checking?.let { Model.fullOrder.indexOf(it) } ?: Model.fullOrder.size
    Model.fullOrder.forEachIndexed { i, kind ->
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(if (i < current) rememberVectorPainter(Icons.Filled.CheckCircle) else kind.icon(), null, Modifier.size(24.dp),
                tint = if (i < current) Green else if (i == current) colors.primary else colors.onSurfaceVariant)
            Text(kind.label, fontSize = 11.sp, fontWeight = if (i == current) FontWeight.Bold else FontWeight.Normal, color = if (i == current) colors.onSurface else colors.onSurfaceVariant)
        }
    }
}

@Composable
private fun LoadingRing(part: Float?, icon: Painter) {
    val color = MaterialTheme.colorScheme.primary
    val spin by rememberInfiniteTransition(label = "spin").animateFloat(0f, 360f, infiniteRepeatable(tween(1000, easing = LinearEasing)), "angle")
    val glow by rememberInfiniteTransition(label = "glow").animateFloat(0.9f, 1.05f, infiniteRepeatable(tween(1200, easing = FastOutSlowInEasing), RepeatMode.Reverse), "size")
    val shown by animateFloatAsState(part ?: 0f, tween(600), label = "part")
    Box(Modifier.size(150.dp), Alignment.Center) {
        Canvas(Modifier.fillMaxSize().padding(8.dp)) {
            drawCircle(color.copy(alpha = 0.10f), radius = size.minDimension / 2 * glow)
            val stroke = Stroke(13.dp.toPx(), cap = StrokeCap.Round)
            drawCircle(color.copy(alpha = 0.18f), style = stroke)
            val brush = Brush.verticalGradient(listOf(Color(0xFF35C3F3), color))
            if (part != null) drawArc(brush, -90f, 360f * shown, false, style = stroke) else drawArc(brush, spin, 100f, false, style = stroke)
        }
        if (part != null) Text("${(part * 100).toInt()}%", fontSize = 34.sp, fontWeight = FontWeight.ExtraBold) else Icon(icon, null, Modifier.size(46.dp), tint = color)
    }
}

/** Thanh mảnh khi đang xem danh sách mà app vẫn tải tiếp phía sau. */
@Composable
private fun LoadingBar(loaded: Int, total: Int, remaining: Long?) = Column(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), Arrangement.spacedBy(5.dp)) {
    LinearProgressIndicator({ if (total > 0) loaded.toFloat() / total else 0f }, Modifier.fillMaxWidth())
    Small(listOfNotNull("Đang tải ${loaded.grouped} / ${total.grouped}", remaining?.let(::aboutLeft)).joinToString(" · "))
}

// Đăng nhập

/** Trang eGov để người dùng tự đăng nhập. App không can thiệp vào nội dung người dùng nhập. */
@Composable
private fun LoginScreen() {
    val context = LocalContext.current
    var error by remember { mutableStateOf<String?>(null) }
    val web = remember {
        newWebView(context).apply {
            webChromeClient = android.webkit.WebChromeClient()
            webViewClient = object : android.webkit.WebViewClient() {
                override fun onPageStarted(view: WebView, url: String?, icon: android.graphics.Bitmap?) { error = null }
                override fun onReceivedError(view: WebView, request: android.webkit.WebResourceRequest, e: android.webkit.WebResourceError) {
                    if (request.isForMainFrame) error = "Không tải được trang: ${webError(request.url, e)}"
                }
                override fun onReceivedSslError(view: WebView, handler: android.webkit.SslErrorHandler, e: android.net.http.SslError) { handler.cancel(); error = sslError(e) }
                override fun onRenderProcessGone(view: WebView, detail: android.webkit.RenderProcessGoneDetail): Boolean { Model.showLogin = false; return true }
            }
            loadUrl(Kind.meeting.url)
        }
    }
    DisposableEffect(Unit) { onDispose { web.destroy() } }
    BackHandler { if (web.canGoBack()) web.goBack() else Model.showLogin = false }
    Scaffold(Modifier.fillMaxSize(), topBar = {
        TopAppBar({ Text("Đăng nhập eGov", fontSize = 18.sp) }, navigationIcon = { IconButton({ Model.showLogin = false }) { Icon(Icons.Filled.Close, "Đóng") } },
            actions = { IconButton({ web.loadUrl(Kind.meeting.url) }) { Icon(Icons.Filled.Refresh, "Tải lại") }; TextButton({ Model.loginDone() }) { Text("Xong", fontWeight = FontWeight.Bold) } })
    }) { inset ->
        Column(Modifier.padding(inset).consumeWindowInsets(inset).imePadding()) {
            Small("Tự nhập tài khoản, mật khẩu, captcha. Khi đã thấy trang chính của eGov, bấm Xong.", Modifier.padding(horizontal = 16.dp, vertical = 8.dp))
            error?.let { Problem(it) }
            AndroidView({ web }, Modifier.fillMaxSize())
        }
    }
}

// Trạng thái

@Composable
private fun StatusScreen(close: () -> Unit) {
    val context = LocalContext.current
    val scope = Model.scope
    var tick by remember { mutableIntStateOf(0) }
    var confirm by remember { mutableStateOf(false) }
    var always by remember { mutableStateOf(Background.isAlwaysOn(context)) }
    // Quay lại từ Cài đặt thì đọc lại các quyền.
    LaunchedEffect(Unit) { while (true) { delay(1500); tick++ } }
    val allowed = remember(tick) { androidx.core.app.NotificationManagerCompat.from(context).areNotificationsEnabled() }
    val free = remember(tick) { Background.ignoresBattery(context) }
    val scheduled = remember(tick) { Background.isScheduled(context) }
    val now = System.currentTimeMillis()
    BackHandler(onBack = close)
    Scaffold(Modifier.fillMaxSize(), containerColor = MaterialTheme.colorScheme.background, topBar = {
        TopAppBar({ Text("Trạng thái", fontSize = 18.sp) }, actions = { TextButton(close) { Text("Xong", fontWeight = FontWeight.Bold) } })
    }) { inset ->
        LazyColumn(contentPadding = inset) {
            item {
                Group("Thông báo") {
                    Line("Quyền thông báo", if (allowed) "Đã bật" else "Đang tắt")
                    if (!allowed) LinkLine("Mở Cài đặt để bật") {
                        context.startActivity(android.content.Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, context.packageName))
                    }
                    Line("Lịch họp đã đặt nhắc", "${Model.data.lists[Kind.meeting]?.let { Reminder.plan(it.items, now).size } ?: 0}")
                }
                Group("Chạy ngầm") {
                    Row(Modifier.padding(horizontal = 16.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text("Luôn chạy ngầm", Modifier.weight(1f), fontSize = 16.sp)
                        Switch(always, { always = it; Background.setAlwaysOn(context, it) })
                    }
                    Line("Android tự gọi định kỳ", if (scheduled) "Đã hẹn" else "Chưa hẹn")
                    Line("Bị hạn chế pin", if (free) "Không" else "Có")
                    if (!free) LinkLine("Bỏ hạn chế pin cho eGov") {
                        @android.annotation.SuppressLint("BatteryLife")
                        val ask = android.content.Intent(android.provider.Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, android.net.Uri.parse("package:${context.packageName}"))
                        runCatching { context.startActivity(ask) }
                    }
                }
                Hint("Bật: khoảng 15 phút app tự xem văn bản mới, có một thông báo cố định, tốn pin hơn. Tắt: Android tự gọi app, máy để yên lâu thì thưa hơn. Nên bỏ hạn chế pin trong cả hai trường hợp.")
                Group(null) {
                    LinkLine("Tải lại toàn bộ văn bản") { Model.lists.values.forEach { scope.launch { it.reload(everything = true) } }; close() }
                }
                Hint("Bình thường app chỉ tải phần mới và tự tải lại hết mỗi tuần. Dùng khi thấy danh sách thiếu hoặc sai.")
                Group("Tài khoản") {
                    LinkLine("Mở trang đăng nhập eGov") { close(); Model.openLogin() }
                    LinkLine("Xoá dữ liệu", Red) { confirm = true }
                }
                Group("Các lượt chạy nền") {
                    if (Model.data.runs.isEmpty()) Small("Chưa có lượt nào.", Modifier.padding(16.dp))
                }
            }
            items(Model.data.runs) { run ->
                Column(Modifier.padding(horizontal = 32.dp, vertical = 6.dp)) {
                    Text(formatTime(run.start, "HH:mm:ss dd/MM/yyyy"), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    Small(listOfNotNull(run.result, run.end?.let { "${(it - run.start) / 1000} giây" }).joinToString(" · "))
                }
            }
            item { Hint("Chỉ giữ 100 lượt gần nhất. eGov cho Android ${BuildConfig.VERSION_NAME}.") }
        }
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("Xoá dữ liệu trên máy này?") },
        text = { Text("Có thể chỉ xoá danh sách và lịch nhắc, hoặc xoá tất cả và đăng xuất.") },
        confirmButton = {
            Column(horizontalAlignment = Alignment.End) {
                TextButton({ confirm = false; scope.launch { Model.clear(false) } }) { Text("Xoá danh sách và lịch nhắc", color = Red) }
                TextButton({ confirm = false; scope.launch { Model.clear(true) } }) { Text("Xoá tất cả và đăng xuất", color = Red) }
                TextButton({ confirm = false }) { Text("Huỷ") }
            }
        })
}

@Composable
private fun Group(title: String?, content: @Composable ColumnScope.() -> Unit) {
    if (title != null) Text(title, Modifier.padding(start = 32.dp, top = 18.dp, bottom = 6.dp), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant)
    Column(Modifier.padding(horizontal = 16.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(MaterialTheme.colorScheme.surfaceContainer).padding(vertical = 4.dp), content = content)
}

@Composable
private fun Line(name: String, value: String) = Row(Modifier.padding(horizontal = 16.dp, vertical = 11.dp)) {
    Text(name, Modifier.weight(1f), fontSize = 16.sp)
    Text(value, fontSize = 16.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun LinkLine(text: String, color: Color = MaterialTheme.colorScheme.primary, click: () -> Unit) =
    Text(text, Modifier.fillMaxWidth().clickable(onClick = click).padding(horizontal = 16.dp, vertical = 12.dp), color = color, fontSize = 16.sp)

@Composable
private fun Hint(text: String) = Small(text, Modifier.padding(start = 32.dp, end = 32.dp, top = 8.dp, bottom = 12.dp))
