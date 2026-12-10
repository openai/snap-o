---
layout: guide
title: Network Guide · Snap-O
description: Add Snap-O Network to an Android app using OkHttp, Ktor, or
  HttpURLConnection.
styles:
- guide.css
- network-inspector.css
languages:
- bash
- kotlin
- toml
breadcrumbs:
- label: Snap-O
  href: index.html
setup: network
guide_links:
- label: Add the library
  section: install
- label: Inspect a request
  section: verify
preview:
  image: network-pane.jpg
  width: 792
  height: 374
  narrow: {image: network-response.jpg, width: 400, height: 374}
  alt: A GET request to /api/tasks returned 200 OK in 84 ms. The response contains one pending task.
---

# Network inspector {#network-guide}

Pick a request to see what your app sent, what came back, and how long it took.
{.lead}

## Add the Network library {#install data-step="1"}

Choose the library for your app’s HTTP client. Use the live version in debug builds and its no-op counterpart in release builds. Both have the same API, so your client code can stay the same.

<details id="maven-central" markdown="1">
<summary>Need to add Maven Central?</summary>

Most projects already have `mavenCentral()`. If yours doesn’t, add it to the repositories in your settings file. Snap-O publishes the [Android libraries on Maven Central](https://central.sonatype.com/namespace/com.openai.snapo).

``` { .kotlin title="settings.gradle.kts" data-emphasis-lines="4" }
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}
```

</details>

<div class="dependency-options" markdown="1">

<details markdown="1">
<summary>OkHttp or Ktor</summary>

This works with OkHttp and Ktor’s OkHttp engine.

<div class="dependency-tabs" data-label="OkHttp dependency format" markdown="1">

<div id="okhttp-catalog-panel" data-tab="Version catalog" markdown="1">

``` { .toml title="gradle/libs.versions.toml" data-emphasis-lines="2,5,6" }
[versions]
snapo = "16.0.0"

[libraries]
snapo-network-okhttp3 = { module = "com.openai.snapo:network-okhttp3", version.ref = "snapo" }
snapo-network-okhttp3-noop = { module = "com.openai.snapo:network-okhttp3-noop", version.ref = "snapo" }
```

``` { .kotlin title="app/build.gradle.kts" data-emphasis-lines="2,3" }
dependencies {
    debugImplementation(libs.snapo.network.okhttp3)
    releaseImplementation(libs.snapo.network.okhttp3.noop)
}
```

</div>

<div id="okhttp-direct-panel" data-tab="Direct dependency" markdown="1">

``` { .kotlin title="app/build.gradle.kts" data-emphasis-lines="2,3" }
dependencies {
    debugImplementation("com.openai.snapo:network-okhttp3:16.0.0")
    releaseImplementation("com.openai.snapo:network-okhttp3-noop:16.0.0")
}
```

</div>

</div>

</details>

<details markdown="1">
<summary>HttpURLConnection</summary>

Use the HttpURLConnection interceptor on Android 7.0 (API 24) or newer.

<div class="dependency-tabs" data-label="HttpURLConnection dependency format" markdown="1">

<div id="httpurlconnection-catalog-panel" data-tab="Version catalog" markdown="1">

``` { .toml title="gradle/libs.versions.toml" data-emphasis-lines="2,5,6" }
[versions]
snapo = "16.0.0"

[libraries]
snapo-network-httpurlconnection = { module = "com.openai.snapo:network-httpurlconnection", version.ref = "snapo" }
snapo-network-httpurlconnection-noop = { module = "com.openai.snapo:network-httpurlconnection-noop", version.ref = "snapo" }
```

``` { .kotlin title="app/build.gradle.kts" data-emphasis-lines="2,3" }
dependencies {
    debugImplementation(libs.snapo.network.httpurlconnection)
    releaseImplementation(libs.snapo.network.httpurlconnection.noop)
}
```

</div>

<div id="httpurlconnection-direct-panel" data-tab="Direct dependency" markdown="1">

``` { .kotlin title="app/build.gradle.kts" data-emphasis-lines="2,3" }
dependencies {
    debugImplementation("com.openai.snapo:network-httpurlconnection:16.0.0")
    releaseImplementation("com.openai.snapo:network-httpurlconnection-noop:16.0.0")
}
```

</div>

</div>

</details>

</div>

## Add request interceptors {#connect data-step="2"}

Add the interceptor once, where your app builds its client. Snap-O will show requests from that client. For WebSockets, use the wrapped factory below.

### OkHttp

``` { .kotlin title="Kotlin" }
import com.openai.snapo.network.okhttp3.SnapOOkHttpInterceptor

val client = OkHttpClient.Builder()
    .addInterceptor(SnapOOkHttpInterceptor())
    .build()
```

<div class="notice" markdown="span">
Requests are buffered on the device for up to five minutes by default, so Snap-O can open after the app starts and still show recent traffic.
</div>

<details markdown="1">
<summary>Ktor with the OkHttp engine</summary>

Attach the same interceptor through Ktor's OkHttp engine.

``` { .kotlin title="Kotlin" }
import com.openai.snapo.network.okhttp3.SnapOOkHttpInterceptor

val client = HttpClient(OkHttp) {
    engine {
        addInterceptor(SnapOOkHttpInterceptor())
    }
}
```

If your app already builds an OkHttp client, pass that client to Ktor instead.

``` { .kotlin title="Kotlin · preconfigured client" }
val okHttpClient = OkHttpClient.Builder()
    .addInterceptor(SnapOOkHttpInterceptor())
    .build()

val client = HttpClient(OkHttp) {
    engine {
        preconfigured = okHttpClient
    }
}
```

</details>

<details markdown="1">
<summary>HttpURLConnection</summary>

Open the connection through the Snap-O interceptor. Response details are captured when your app reads the response code or response stream.

``` { .kotlin title="Kotlin" }
import com.openai.snapo.network.httpurlconnection.SnapOHttpUrlInterceptor

val interceptor = SnapOHttpUrlInterceptor()
val connection = interceptor.open(URL("https://example.com"))

connection.connect()
connection.inputStream.use { body ->
    // Read the response.
}
connection.disconnect()
```

You can also wrap a connection created elsewhere.

``` { .kotlin title="Kotlin · existing connection" }
val existing = URL("https://example.com")
    .openConnection() as HttpURLConnection
val connection = SnapOHttpUrlInterceptor().intercept(existing)
```

</details>

<details markdown="1">
<summary>WebSockets</summary>

Create WebSockets through the wrapped factory. Regular HTTP calls can continue using the original client.

``` { .kotlin title="Kotlin · OkHttp" }
import com.openai.snapo.network.okhttp3.withSnapOInterceptor

val webSocketFactory = client.withSnapOInterceptor()
val webSocket = webSocketFactory.newWebSocket(request, listener)
```

For Ktor, use the same preconfigured OkHttp client for HTTP traffic, wrap its WebSocket factory, and install Ktor's `WebSockets` plugin.

``` { .kotlin title="Kotlin · Ktor WebSockets" }
val okHttpClient = OkHttpClient.Builder()
    .addInterceptor(SnapOOkHttpInterceptor())
    .build()

val client = HttpClient(OkHttp) {
    engine {
        preconfigured = okHttpClient
        webSocketFactory = okHttpClient.withSnapOInterceptor()
    }
    install(WebSockets)
}
```

</details>

## Inspect your first request {#verify data-step="3"}

1. Run your debug build on a phone or emulator and select it in Snap-O.
2. Press `⌘⌥I` to open **Tools → Show Tool Pane**. Click **Network** next to your app.
3. In your app, open a screen that loads data or pull to refresh.
4. Select the new request. You’ll see its URL, status, and timing at the top. Expand **Response Body** to see the data your app received.

Nothing showing up? Check that the screen uses [the client you connected](#connect), then [try these checks](#troubleshoot).

Each running app process has one picker row, with shortcuts for its available tools. At startup, Snap-O restores your last app and tool when available, or selects another available app. During a session, it keeps captured requests visible through disconnects and reconnects when the selected app returns.
{.notice}

If the selected Android app stops, click **Open app** on the waiting screen when available, or launch it on your device.

### Filter traffic

Right-click a request to add its host to the exclusion filter. Exclusion filters are saved across sessions. Use the settings button beside the exclusion summary to add or remove filters. You can also search requests without changing your saved filters. During the same Snap-O session, the search text returns when the Android app process restarts.

### Inspect responses

Use the arrow keys to move between requests. Server-Sent Events show whether the stream is pending, streaming, closed, or offline. When a response body is unavailable, Snap-O explains whether it is no longer retained or is not cached on this Mac. If loading fails while connected, click **Retry**.

For a gzip-compressed request body, Network Inspector and `snapo-network show` preview up to 1 MiB of decoded text. Both label a truncated preview. Exports and `snapo-network show --json` retain the captured bytes.

The request list follows new calls at the bottom, or at the top when sorted newest-first. Scroll away from that edge to pause, then return to resume. While paused, the list keeps the same request in view as calls arrive or sorting changes. Your selected request stays selected.

Right-click an HTTP request and choose **Copy as cURL** to copy its method, headers, and captured body. The command preserves binary bodies and text beginning with `@`. With Android Network 15.3.0 or later, cURL treats brackets and braces in the copied URL as literal characters.

### Intercept requests {#python-overrides}

Use `snapo-network intercept` to change a real API response or return mock data. Open **Registered overrides** to see the HTTP method and path for each active route. Select an edited request to inspect the delivered and original responses. Follow the [Network Interception guide](network-intercept.md) for requirements, examples, and supported traffic.

## Command line {#cli}

Use `snapo-network` to read requests and responses from your terminal. It works on macOS and Linux without the Mac app running.

<details markdown="1">
<summary>Install the command-line tool</summary>

You’ll need Python 3, [`adb`](screen-capture.md#platform-tools), and Network enabled in your app.

On macOS, the tool comes with Snap-O. Run this to make it available in your terminal:

```bash
export PATH="/Applications/Snap-O.app/Contents/MacOS:$PATH"
```

On Linux, or on macOS without Snap-O, download it directly:

```bash
mkdir -p ~/.local/bin
curl -fsSL https://raw.githubusercontent.com/openai/snap-o/main/skills/snap-o-network-inspector/scripts/snapo-network -o ~/.local/bin/snapo-network
chmod +x ~/.local/bin/snapo-network
export PATH="$HOME/.local/bin:$PATH"
```

Add the `export` line to your shell settings to keep it for future terminal sessions.

</details>

Find your app, list its requests, then open one:
{style="margin-top: 18px"}

```bash
snapo-network list --json
snapo-network requests -s SERIAL -n SOCKET --no-stream --json
snapo-network show -s SERIAL -n SOCKET -r REQUEST_ID --json
```

Use the `deviceId` and `socketName` from the first command for `SERIAL` and `SOCKET`. Replace `REQUEST_ID` with an ID from the request list.

Leave out `--no-stream` to watch new requests as they happen. To change or mock responses, see [Network Interception](network-intercept.md). Run `snapo-network --help` for more commands.

## Codex skill {#agents}

The [Network Inspector skill](https://github.com/openai/snap-o/tree/main/skills/snap-o-network-inspector) includes the CLI. Once your app is connected, try asking Codex “Which request failed when I refreshed this screen?”

## Troubleshooting {#troubleshoot data-step="4"}

- Confirm the device is online and authorized in `adb devices`.
- Confirm the installed variant includes the debug interceptor, not the no-op release artifact.
- Make sure the request uses the exact OkHttp client, Ktor engine, or HttpURLConnection wrapper you configured.
- Keep the Android app process running and select the newest process after an app restart.
- Update the Snap-O desktop app and Android dependency together if a protocol mismatch appears.
- The replay buffer retains up to five minutes, 10,000 events, or 16 MiB of total event data, whichever limit is reached first.
- Individual request and response bodies are captured up to 5 MiB by default. Larger bodies are truncated.
- Android Network 15.3.0 and later skip a server-sent event that exceeds 1,048,576 UTF-16 code units. Capture resumes after the next blank line. Event numbers include skipped events.

## Advanced setup {#advanced data-step="5"}

Debug builds initialize the on-device server automatically through `SnapONetworkInitProvider`. Release builds do not start the server unless Network is explicitly enabled. Most apps should keep the defaults and use the no-op release artifact.

<details markdown="1">
<summary>Enable Network in release builds</summary>

If you intentionally include the real network dependency in a release build, add the following metadata directly to your application's `<application>` element. This opt-in applies only to Network. No-op release artifacts remain the recommended setup for most apps.

``` { .xml title="AndroidManifest.xml" }
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
    <application>
        <meta-data
            android:name="snapo.network.allow_release"
            android:value="true" />
    </application>
</manifest>
```

</details>

<details markdown="1">
<summary>Provider configuration</summary>

The provider supports automatic initialization, main-process filtering, and replay limits. Manifest overrides must use Android manifest-merger directives because the library already declares these metadata entries.

``` { .xml title="AndroidManifest.xml" }
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:tools="http://schemas.android.com/tools">

    <application>
        <provider
            android:name="com.openai.snapo.network.SnapONetworkInitProvider"
            android:authorities="${applicationId}.snapo-network-init"
            android:exported="false">
            <meta-data
                android:name="snapo.auto_init"
                android:value="false"
                tools:replace="android:value" />
        </provider>
    </application>
</manifest>
```

| Metadata key | Default | Purpose |
| --- | --- | --- |
| `snapo.auto_init` | `true` | Starts the tool during app initialization. |
| `snapo.main_process_only` | `true` | Restricts automatic initialization to the app's main process. |
| `snapo.buffer_window_ms` | `300000` | Sets the rolling replay window in milliseconds. |
| `snapo.max_events` | `10000` | Caps the number of events retained for replay. |
| `snapo.max_bytes` | `16777216` | Caps total retained event data at 16 MiB. |

</details>

<details markdown="1">
<summary>Manual initialization</summary>

If automatic initialization is disabled, initialize the tool from your application process with a custom `NetworkInspectorConfig`.

``` { .kotlin title="Kotlin" }
import com.openai.snapo.network.NetworkInspector
import com.openai.snapo.network.NetworkInspectorConfig
import kotlin.time.Duration.Companion.minutes

NetworkInspector.initialize(
    application,
    NetworkInspectorConfig(
        bufferWindow = 10.minutes,
        maxBufferedEvents = 20_000,
        maxBufferedBytes = 32L * 1024 * 1024,
    ),
)
```

</details>
