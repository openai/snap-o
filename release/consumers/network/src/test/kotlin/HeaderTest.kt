package com.example.consumer

import org.junit.Assert.assertEquals
import org.junit.Test

class HeaderTest {
    @Test
    fun serializesHeaderWithHostJsonLibrary() {
        val response = headerResponse("label", "sample")
        assertEquals("""{"name":"label","value":"sample"}""", response.body.decodeToString())
    }
}
