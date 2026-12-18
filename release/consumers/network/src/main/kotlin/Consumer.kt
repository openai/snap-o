package com.example.consumer

import com.openai.snapo.network.InterceptionHeader
import com.openai.snapo.tool.ToolHttpResponse
import kotlinx.serialization.json.Json

fun headerResponse(name: String, value: String): ToolHttpResponse {
    val header = InterceptionHeader(name, value)
    return ToolHttpResponse.json(Json.encodeToString(InterceptionHeader.serializer(), header))
}
