package com.example.consumer

import com.openai.snapo.network.httpurlconnection.SnapOHttpUrlInterceptor
import java.net.URL

fun read(url: URL): String = SnapOHttpUrlInterceptor().use { inspector ->
    val connection = inspector.open(url)
    try {
        connection.inputStream.bufferedReader().use { it.readText() }
    } finally {
        connection.disconnect()
    }
}
