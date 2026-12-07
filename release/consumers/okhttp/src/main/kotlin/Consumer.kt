package com.example.consumer

import com.openai.snapo.network.okhttp3.SnapOOkHttpInterceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import java.net.URL

fun read(url: URL): String = SnapOOkHttpInterceptor().use { inspector ->
    val client = OkHttpClient.Builder().addInterceptor(inspector).build()
    client.newCall(Request.Builder().url(url).build()).execute().use { it.body.string() }
}
