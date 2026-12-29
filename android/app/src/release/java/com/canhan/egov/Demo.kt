package com.canhan.egov

import android.content.Context
import android.content.Intent

/** Bản phát hành không có dữ liệu mẫu. */
object Demo {
    const val status = false
    const val info = false
    val file: Int? = null
    val filter = Filter.all
    fun start(@Suppress("UNUSED_PARAMETER") intent: Intent) {}
    fun page(): DocumentPage? = null
    fun html(@Suppress("UNUSED_PARAMETER") context: Context): String? = null
}
