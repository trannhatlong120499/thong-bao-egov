@file:OptIn(ExperimentalMaterial3Api::class)

package com.canhan.egov

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import android.webkit.WebView
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculateCentroid
import androidx.compose.foundation.gestures.calculateCentroidSize
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File

/** Màn hình đọc văn bản. App chỉ đọc, không có nút xử lý nào. */
@Composable
fun DocumentScreen(page: DocumentPage, close: () -> Unit) {
    val context = LocalContext.current
    val item = page.item
    val url = item.documentUrl
    val scope = rememberCoroutineScope()
    val model = remember {
        Files.clear(context)
        DocumentModel(context, url ?: page.kind.url, Demo.html(context)).also { it.start() }
    }
    // Chưa có liên kết tới trang chi tiết thì chỉ còn cách mở trang web.
    var showWeb by remember { mutableStateOf(url == null && !Model.demo) }
    var info by remember { mutableStateOf(Demo.info) }
    var full by remember { mutableStateOf(false) }
    var menu by remember { mutableStateOf(false) }
    DisposableEffect(Unit) { onDispose { model.close() } }
    LaunchedEffect(showWeb) { if (!showWeb) { model.load(); Demo.file?.let { if (model.detail != null) model.selected = it } } }
    LaunchedEffect(model.detail) { if (model.detail != null) Model.lists[page.kind]?.markViewed(item) }
    LaunchedEffect(model.detail, model.selected) { model.openSelected() }
    BackHandler {
        when {
            full -> full = false
            showWeb && model.web.canGoBack() -> model.web.goBack()
            showWeb && url != null -> showWeb = false
            else -> close()
        }
    }
    val file = model.currentFile

    Scaffold(Modifier.fillMaxSize(), containerColor = MaterialTheme.colorScheme.background, topBar = {
        if (!full) TopAppBar({ Text(item.no.ifEmpty { "Văn bản" }, fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            navigationIcon = { IconButton(close) { Icon(Icons.AutoMirrored.Filled.ArrowBack, "Quay lại") } },
            actions = {
                if (showWeb) {
                    IconButton({ model.web.reload() }) { Icon(Icons.Filled.Refresh, "Tải lại") }
                    if (url != null) TextButton({ showWeb = false }) { Text("Bản dễ đọc") }
                } else {
                    if (file != null) IconButton({ Files.share(context, file) }) { Icon(Icons.Filled.Share, "Chia sẻ tệp") }
                    Box {
                        IconButton({ menu = true }) { Icon(Icons.Filled.MoreVert, "Thêm") }
                        DropdownMenu(menu, { menu = false }) {
                            if (file != null && !info) DropdownMenuItem({ Text("Toàn màn hình") }, { menu = false; full = true })
                            if (file != null) DropdownMenuItem({ Text("Mở bằng ứng dụng khác") }, { menu = false; Files.openWith(context, file) })
                            if (url != null) DropdownMenuItem({ Text("Mở trang eGov") }, { menu = false; showWeb = true })
                        }
                    }
                }
            })
    }) { inset ->
        Box(Modifier.fillMaxSize().padding(if (full) PaddingValues() else inset).consumeWindowInsets(inset)) {
            // Trang eGov luôn nằm dưới để app đọc; bản dễ đọc là lớp kín phủ lên.
            AndroidView({ model.web }, Modifier.fillMaxSize().imePadding())
            if (!showWeb) Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                Column(Modifier.fillMaxSize()) {
                    if (!full) {
                        var whole by remember { mutableStateOf(false) }
                        // Chạm để xem trọn trích yếu.
                        if (item.title.isNotEmpty()) Text(item.title, Modifier.fillMaxWidth().clickable { whole = !whole }.padding(horizontal = 16.dp, vertical = 6.dp),
                            fontSize = 15.sp, lineHeight = 20.sp, fontWeight = FontWeight.Medium, maxLines = if (whole) Int.MAX_VALUE else 2, overflow = TextOverflow.Ellipsis)
                        SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 4.dp)) {
                            listOf("Nội dung", "Thông tin").forEachIndexed { i, name ->
                                SegmentedButton((i == 1) == info, { info = i == 1 }, SegmentedButtonDefaults.itemShape(i, 2), icon = {}) { Text(name) }
                            }
                        }
                    }
                    if (info) Info(page, model) { model.selected = it; info = false }
                    else Content(model, full, { full = !full }, { info = true }, if (url == null) null else ({ showWeb = true }), { scope.launch { model.retry() } }, { scope.launch { model.openSelected(again = true) } })
                }
            }
        }
    }
}

@Composable
private fun Content(model: DocumentModel, full: Boolean, tap: () -> Unit, showInfo: () -> Unit, showWeb: (() -> Unit)?, retry: () -> Unit, retryFile: () -> Unit) {
    val files = model.detail?.files.orEmpty()
    val colors = MaterialTheme.colorScheme
    if (files.size > 1 && !full) Row(Modifier.horizontalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 6.dp), Arrangement.spacedBy(8.dp)) {
        files.forEachIndexed { i, file ->
            val on = i == model.selected
            Text(file.name, Modifier.clip(CircleShape).background(if (on) colors.primary else colors.surfaceContainerHigh).clickable { model.selected = i }.widthIn(max = 230.dp).padding(horizontal = 14.dp, vertical = 8.dp),
                color = if (on) colors.onPrimary else colors.onSurface, fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
    if (!full) HorizontalDivider(color = colors.outlineVariant)
    val state = model.files[model.selected]
    val error = model.error
    when {
        error != null && model.detail == null -> Trouble(error, showWeb) {
            if (model.needsLogin) Button({ Model.openLogin() }) { Text("Đăng nhập eGov") }
            OutlinedButton(retry) { Text("Thử lại") }
        }
        model.detail == null -> Wait("Đang mở văn bản…")
        files.isEmpty() -> Trouble("Văn bản này không có tệp đính kèm.", showWeb) { OutlinedButton(showInfo) { Text("Xem thông tin") } }
        state is FileState.Ready -> key(state.file) { FileView(state.file, tap) }
        state is FileState.Failed -> Trouble(state.message, showWeb) { OutlinedButton(retryFile) { Text("Thử lại") } }
        else -> Wait("Đang tải tệp…")
    }
}

@Composable
private fun Wait(text: String) = Column(Modifier.fillMaxSize(), Arrangement.spacedBy(12.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
    CircularProgressIndicator()
    Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant)
}

@Composable
private fun Trouble(text: String, showWeb: (() -> Unit)?, actions: @Composable () -> Unit) =
    Column(Modifier.fillMaxSize().padding(24.dp), Arrangement.spacedBy(10.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        Icon(Icons.Filled.Info, null, Modifier.size(40.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(text, textAlign = TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant)
        actions()
        if (showWeb != null) TextButton(showWeb) { Text("Mở trang eGov") }
    }

@Composable
private fun Info(page: DocumentPage, model: DocumentModel, open: (Int) -> Unit) {
    val x = page.item
    // Trong lúc trang chưa đọc xong thì dùng thông tin đã có ở danh sách.
    val fields = model.detail?.fields ?: listOf("Trích yếu" to x.title, "Số ký hiệu" to x.no, Field.serial.label(page.kind) to x.serial,
        "CQ ban hành" to x.from, "Loại văn bản" to x.kind, "Người ký" to x.signer, "Ngày ban hành" to x.issued, "Ngày nhận" to x.received).filter { it.second.isNotEmpty() }
    SelectionContainer {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(vertical = 8.dp)) {
            items(fields) { (name, value) ->
                Column(Modifier.padding(horizontal = 16.dp, vertical = 7.dp)) {
                    Text(name, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(value, fontSize = 16.sp)
                }
            }
            val files = model.detail?.files.orEmpty()
            if (files.isNotEmpty()) item { Text("Tệp đính kèm", Modifier.padding(start = 16.dp, top = 14.dp), fontSize = 14.sp, fontWeight = FontWeight.SemiBold, color = MaterialTheme.colorScheme.onSurfaceVariant) }
            itemsIndexed(files) { i, file -> Text(file.name, Modifier.fillMaxWidth().clickable { open(i) }.padding(horizontal = 16.dp, vertical = 10.dp), color = MaterialTheme.colorScheme.primary) }
        }
    }
}

// Trình đọc tệp

@Composable
private fun FileView(file: File, tap: () -> Unit) {
    val context = LocalContext.current
    when {
        file.extension == "pdf" -> PdfView(file, tap)
        file.extension in listOf("jpg", "jpeg", "png", "gif", "webp", "bmp") -> {
            val image by produceState<Bitmap?>(null) { value = withContext(Dispatchers.IO) { picture(file) } }
            image?.let { Image(it.asImageBitmap(), "Ảnh đính kèm", Modifier.fillMaxSize().clickable(onClick = tap), contentScale = ContentScale.Fit) } ?: Wait("Đang mở ảnh…")
        }
        Office.canPreview(file) -> {
            val html by produceState<Result<String?>?>(null) { value = Result.success(withContext(Dispatchers.IO) { Office.html(file) }) }
            val ready = html
            if (ready == null) Wait("Đang mở tệp…") else ready.getOrNull()?.let { OfficeView(it, file) } ?: Outside(file)
        }
        else -> Outside(file)
    }
}

@Composable
private fun Outside(file: File) {
    val context = LocalContext.current
    Trouble("Tệp .${file.extension} cần mở bằng ứng dụng khác, ví dụ WPS Office hoặc Google Docs.", null) {
        Button({ Files.openWith(context, file) }) { Text("Mở bằng…") }
    }
}

@Composable
private fun OfficeView(html: String, file: File) {
    val context = LocalContext.current
    Column(Modifier.fillMaxSize()) {
        AndroidView({
            // Chỉ hiện chữ và bảng: không mã chạy, không mạng.
            WebView(it).apply {
                settings.javaScriptEnabled = false
                settings.blockNetworkLoads = true
                settings.allowFileAccess = false
                settings.builtInZoomControls = true
                settings.displayZoomControls = false
                loadDataWithBaseURL(null, html, "text/html", "utf-8", null)
            }
        }, Modifier.weight(1f).fillMaxWidth(), onRelease = { it.destroy() })
        Row(Modifier.fillMaxWidth().background(MaterialTheme.colorScheme.surfaceContainer).padding(start = 16.dp), verticalAlignment = Alignment.CenterVertically) {
            Text("Xem nhanh, có thể thiếu hình và bố cục", Modifier.weight(1f), fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
            TextButton({ Files.openWith(context, file) }) { Text("Mở đầy đủ") }
        }
    }
}

private fun picture(file: File): Bitmap? {
    val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(file.path, size)
    return BitmapFactory.decodeFile(file.path, BitmapFactory.Options().apply { inSampleSize = (maxOf(size.outWidth, size.outHeight) / 2400).coerceAtLeast(1) })
}

/** PDF qua PdfRenderer có sẵn của Android. */
class PdfPages(file: File) {
    private val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    private val renderer = try { PdfRenderer(descriptor) } catch (e: Exception) { descriptor.close(); throw e }
    private val lock = Mutex()
    private var closed = false
    /** Cao chia rộng của từng trang. */
    val shapes: List<Float> = List(renderer.pageCount) { i -> renderer.openPage(i).use { it.height.toFloat() / it.width } }

    suspend fun draw(index: Int, width: Int): Bitmap? = withContext(Dispatchers.IO) {
        lock.withLock {
            if (closed) return@withLock null
            renderer.openPage(index).use { page ->
                Bitmap.createBitmap(width, (width * shapes[index]).toInt().coerceIn(1, 8000), Bitmap.Config.ARGB_8888).also {
                    it.eraseColor(android.graphics.Color.WHITE)
                    page.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                }
            }
        }
    }

    suspend fun close() = lock.withLock { closed = true; renderer.close(); descriptor.close() }
}

@Composable
private fun PdfView(file: File, tap: () -> Unit) {
    val pages by produceState<Result<PdfPages>?>(null) { value = withContext(Dispatchers.IO) { runCatching { PdfPages(file) } } }
    val opened = pages
    if (opened == null) return Wait("Đang mở tệp…")
    // PDF có mật khẩu hoặc hỏng.
    val pdf = opened.getOrNull() ?: return Outside(file)
    DisposableEffect(pdf) { onDispose { Model.scope.launch { pdf.close() } } }

    val list = rememberLazyListState()
    val side = rememberScrollState()
    val scope = rememberCoroutineScope()
    var zoom by remember { mutableFloatStateOf(1f) }
    // Đang chụm tay thì chỉ phóng hình; thả tay mới vẽ lại cho nét.
    var pinch by remember { mutableFloatStateOf(1f) }
    var center by remember { mutableStateOf(Offset.Zero) }

    BoxWithConstraints(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.surfaceContainerHighest).clipToBounds()) {
        val screen = constraints.maxWidth
        fun apply(factor: Float, at: Offset) {
            val next = (zoom * factor).coerceIn(1f, 4f)
            val real = next / zoom
            val x = (side.value + at.x) * real - at.x
            val y = (list.firstVisibleItemScrollOffset + at.y) * (real - 1)
            zoom = next
            pinch = 1f
            // Giữ nguyên chỗ đang nhìn, sau khi các trang đã đổi cỡ.
            scope.launch { withFrameNanos {}; withFrameNanos {}; side.scrollTo(x.toInt()); list.scrollBy(y) }
        }
        Box(Modifier.fillMaxSize()
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    var begin = 0f
                    while (true) {
                        val event = awaitPointerEvent(PointerEventPass.Initial)
                        if (event.changes.count { it.pressed } >= 2) {
                            val size = event.calculateCentroidSize(useCurrent = true)
                            if (begin == 0f) { begin = size; center = event.calculateCentroid(useCurrent = true) }
                            if (begin > 0f) pinch = (size / begin).coerceIn(0.5f / zoom, 5f / zoom)
                            event.changes.forEach { it.consume() }
                        } else if (begin > 0f) { apply(pinch, center); begin = 0f; event.changes.forEach { it.consume() } }
                        if (event.changes.none { it.pressed }) break
                    }
                }
            }
            .pointerInput(Unit) { detectTapGestures(onDoubleTap = { apply(if (zoom > 1.05f) 1f / zoom else 2.2f, it) }, onTap = { tap() }) }
            .graphicsLayer { scaleX = pinch; scaleY = pinch; if (size.width > 0) transformOrigin = TransformOrigin(center.x / size.width, center.y / size.height) }
            .horizontalScroll(side, enabled = zoom > 1f)) {
            LazyColumn(Modifier.width(with(LocalDensity.current) { (screen * zoom).toDp() }).fillMaxHeight(), list, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                itemsIndexed(pdf.shapes) { i, shape ->
                    val width = (screen * zoom).toInt().coerceAtMost(maxOf(screen, 2400))
                    val image by produceState<Bitmap?>(null, width) { pdf.draw(i, width)?.let { value = it } }
                    Box(Modifier.fillMaxWidth().aspectRatio(1 / shape).background(Color.White)) {
                        image?.let { Image(it.asImageBitmap(), "Trang ${i + 1}", Modifier.fillMaxSize(), contentScale = ContentScale.FillBounds) }
                    }
                }
            }
        }
        if (pdf.shapes.size > 1) {
            val now by remember { derivedStateOf { list.firstVisibleItemIndex + 1 } }
            Text("$now / ${pdf.shapes.size}", Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(bottom = 18.dp).background(Color.Black.copy(alpha = 0.6f), CircleShape).padding(horizontal = 14.dp, vertical = 6.dp),
                color = Color.White, fontSize = 13.sp)
        }
    }
}
