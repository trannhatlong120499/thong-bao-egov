package com.canhan.egov

import android.Manifest
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.widget.FrameLayout
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.ui.platform.ComposeView
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    private lateinit var host: WebHost
    private val askNotifications = registerForActivityResult(ActivityResultContracts.RequestPermission()) {}

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        Demo.start(intent)
        host = WebHost(this)
        // Trang eGov chạy ẩn nằm dưới, giao diện của app là một lớp kín phủ lên trên.
        setContentView(FrameLayout(this).apply {
            addView(host, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
            addView(ComposeView(context).apply { setContent { App() } }, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        })
        if (Build.VERSION.SDK_INT >= 33 && !Model.demo) askNotifications.launch(Manifest.permission.POST_NOTIFICATIONS)
        if (savedInstanceState == null) follow(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        follow(intent)
    }

    /** Mở từ thông báo thì tới đúng chỗ. */
    private fun follow(intent: Intent) {
        val target = intent.getStringExtra("open") ?: return
        if (target == "login") Model.openLogin()
        Kind.entries.find { it.name == target }?.let { Model.tab = it }
    }

    override fun onStart() {
        super.onStart()
        WebHost.current = host
        Model.visible = true
        Model.scope.launch { Model.appOpened() }
    }

    override fun onStop() {
        super.onStop()
        Model.visible = false
    }

    override fun onDestroy() {
        if (WebHost.current === host) WebHost.current = null
        host.removeAllViews()
        super.onDestroy()
    }
}
