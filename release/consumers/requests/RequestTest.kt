package com.example.consumer

import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Test

class RequestTest {
    @Test
    fun readsResponseThroughInterceptor() {
        MockWebServer().use { server ->
            server.start()
            server.enqueue(MockResponse.Builder().body("sample").build())
            assertEquals("sample", read(server.url("/sample").toUrl()))
        }
    }
}
